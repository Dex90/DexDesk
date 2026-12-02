// Dex Server: il "centralino" di DexDesk sul mini PC sempre acceso.
//   - avvia e tiene accesi hbbs/hbbr (server RustDesk) e il tunnel Cloudflare;
//   - smista su un solo indirizzo HTTPS: /ws/id e /ws/relay (WebSocket di DexDesk),
//     /wake (Accendi, Wake on LAN sulla rete di casa) e la pagina web /.
package main

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"html/template"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type PC struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	MAC  string `json:"mac"`
}

type Config struct {
	Listen string `json:"listen"`
	Token  string `json:"token"`
	PCs    []PC   `json:"pcs"`
	// Domain: indirizzo pubblico, es. dex90desk.dpdns.org
	Domain string `json:"domain"`
	// Supervise: se vero avvia e controlla hbbs, hbbr e cloudflared
	Supervise bool `json:"supervise"`
}

var (
	cfgPath string
	mu      sync.Mutex
	cfg     Config
	fails   = map[string][]time.Time{}
)

func loadConfig() error {
	data, err := os.ReadFile(cfgPath)
	if errors.Is(err, os.ErrNotExist) {
		b := make([]byte, 16)
		if _, err := rand.Read(b); err != nil {
			return err
		}
		cfg = Config{Listen: "127.0.0.1:8787", Token: hex.EncodeToString(b), PCs: []PC{}, Supervise: true}
		return saveConfig()
	}
	if err != nil {
		return err
	}
	if err := json.Unmarshal(data, &cfg); err != nil {
		return err
	}
	if cfg.Listen == "" {
		cfg.Listen = "127.0.0.1:8787"
	}
	if len(cfg.Token) < 12 {
		return fmt.Errorf("token troppo corto in %s", cfgPath)
	}
	return nil
}

func saveConfig() error {
	data, _ := json.MarshalIndent(cfg, "", "  ")
	return os.WriteFile(cfgPath, data, 0600)
}

func parseMAC(s string) (net.HardwareAddr, error) {
	s = strings.TrimSpace(strings.ReplaceAll(s, "-", ":"))
	m, err := net.ParseMAC(s)
	if err != nil || len(m) != 6 {
		return nil, fmt.Errorf("MAC non valido: %q", s)
	}
	return m, nil
}

func magicPacket(mac net.HardwareAddr) []byte {
	p := make([]byte, 0, 102)
	for i := 0; i < 6; i++ {
		p = append(p, 0xff)
	}
	for i := 0; i < 16; i++ {
		p = append(p, mac...)
	}
	return p
}

// sendWOL manda il pacchetto in broadcast su ogni scheda di rete, porte 9 e 7.
func sendWOL(mac net.HardwareAddr) error {
	pkt := magicPacket(mac)
	targets := []string{"255.255.255.255"}
	ifaces, _ := net.Interfaces()
	for _, ifc := range ifaces {
		if ifc.Flags&net.FlagUp == 0 || ifc.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := ifc.Addrs()
		for _, a := range addrs {
			ipn, ok := a.(*net.IPNet)
			if !ok || ipn.IP.To4() == nil {
				continue
			}
			ip := ipn.IP.To4()
			bc := make(net.IP, 4)
			for i := 0; i < 4; i++ {
				bc[i] = ip[i] | ^ipn.Mask[i]
			}
			targets = append(targets, bc.String())
		}
	}
	sent := 0
	for _, t := range targets {
		for _, port := range []int{9, 7} {
			c, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.ParseIP(t), Port: port})
			if err != nil {
				continue
			}
			for i := 0; i < 3; i++ {
				if _, err := c.Write(pkt); err == nil {
					sent++
				}
			}
			c.Close()
		}
	}
	if sent == 0 {
		return errors.New("nessun pacchetto inviato")
	}
	return nil
}

func clientIP(r *http.Request) string {
	if ip := r.Header.Get("CF-Connecting-IP"); ip != "" {
		return ip
	}
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	return host
}

// authorized controlla il codice e blocca chi sbaglia troppe volte.
func authorized(r *http.Request, token string) bool {
	ip := clientIP(r)
	mu.Lock()
	defer mu.Unlock()
	now := time.Now()
	recent := fails[ip][:0]
	for _, t := range fails[ip] {
		if now.Sub(t) < 15*time.Minute {
			recent = append(recent, t)
		}
	}
	fails[ip] = recent
	if len(recent) >= 10 {
		return false
	}
	if subtle.ConstantTimeCompare([]byte(token), []byte(cfg.Token)) == 1 {
		return true
	}
	fails[ip] = append(fails[ip], now)
	return false
}

func tokenFrom(r *http.Request) string {
	if h := r.Header.Get("Authorization"); strings.HasPrefix(h, "Bearer ") {
		return strings.TrimPrefix(h, "Bearer ")
	}
	return r.FormValue("token")
}

func findPC(key string) (PC, bool) {
	mu.Lock()
	defer mu.Unlock()
	k := strings.ReplaceAll(strings.TrimSpace(key), " ", "")
	for _, p := range cfg.PCs {
		if strings.ReplaceAll(p.ID, " ", "") == k || strings.EqualFold(p.Name, key) {
			return p, true
		}
	}
	return PC{}, false
}

func handleWake(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "usa POST", http.StatusMethodNotAllowed)
		return
	}
	if !authorized(r, tokenFrom(r)) {
		http.Error(w, "codice errato", http.StatusUnauthorized)
		return
	}
	pc, ok := findPC(r.FormValue("id"))
	if !ok {
		http.Error(w, "PC non registrato", http.StatusNotFound)
		return
	}
	mac, err := parseMAC(pc.MAC)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	if err := sendWOL(mac); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	log.Printf("Accendi: %s (%s) da %s", pc.Name, pc.MAC, clientIP(r))
	if strings.Contains(r.Header.Get("Accept"), "text/html") {
		http.Redirect(w, r, "/?ok="+template.URLQueryEscaper(pc.Name), http.StatusSeeOther)
		return
	}
	w.Write([]byte("ok"))
}

var page = template.Must(template.New("p").Parse(`<!doctype html><html lang="it"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>DexDesk Accendi</title><style>
body{margin:0;font-family:system-ui,sans-serif;background:#0f1020;color:#fff;display:flex;justify-content:center}
main{max-width:420px;width:100%;padding:24px 16px}
h1{font-size:22px;background:linear-gradient(90deg,#7B2FFF,#00C8FF);-webkit-background-clip:text;color:transparent}
input,button{width:100%;box-sizing:border-box;padding:14px;margin:6px 0;border-radius:12px;border:0;font-size:16px}
input{background:#1d1f38;color:#fff}button{background:linear-gradient(90deg,#7B2FFF,#00C8FF);color:#fff;font-weight:600}
.ok{background:#123d2a;padding:12px;border-radius:12px}
</style></head><body><main><h1>DexDesk · Accendi</h1>
{{if .OK}}<p class="ok">Accensione inviata a {{.OK}}</p>{{end}}
<form method="post" action="/wake">
<input name="token" type="password" placeholder="Codice di accesso" autocomplete="current-password" required>
{{range .PCs}}<button name="id" value="{{.ID}}">Accendi {{.Name}}</button>{{else}}<p>Nessun PC registrato.</p>{{end}}
</form></main></body></html>`))

func handleIndex(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/" {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	mu.Lock()
	pcs := append([]PC(nil), cfg.PCs...)
	mu.Unlock()
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	page.Execute(w, map[string]any{"PCs": pcs, "OK": r.URL.Query().Get("ok")})
}

func main() {
	exe, _ := os.Executable()
	flag.StringVar(&cfgPath, "config", filepath.Join(filepath.Dir(exe), "dexserver.json"), "file di configurazione")
	add := flag.String("add", "", "registra un PC: \"ID|Nome|MAC\"")
	wakeNow := flag.String("wake", "", "accende subito il PC con questo ID o nome")
	showToken := flag.Bool("token", false, "mostra il codice di accesso")
	flag.Parse()

	if err := loadConfig(); err != nil {
		log.Fatal(err)
	}
	switch {
	case *showToken:
		fmt.Println(cfg.Token)
		return
	case *add != "":
		parts := strings.Split(*add, "|")
		if len(parts) != 3 {
			log.Fatal("formato: ID|Nome|MAC")
		}
		if _, err := parseMAC(parts[2]); err != nil {
			log.Fatal(err)
		}
		pc := PC{ID: strings.TrimSpace(parts[0]), Name: strings.TrimSpace(parts[1]), MAC: strings.TrimSpace(parts[2])}
		kept := cfg.PCs[:0]
		for _, p := range cfg.PCs {
			if p.ID != pc.ID {
				kept = append(kept, p)
			}
		}
		cfg.PCs = append(kept, pc)
		if err := saveConfig(); err != nil {
			log.Fatal(err)
		}
		fmt.Println("PC registrato:", pc.Name)
		return
	case *wakeNow != "":
		pc, ok := findPC(*wakeNow)
		if !ok {
			log.Fatal("PC non registrato")
		}
		mac, err := parseMAC(pc.MAC)
		if err != nil {
			log.Fatal(err)
		}
		if err := sendWOL(mac); err != nil {
			log.Fatal(err)
		}
		fmt.Println("Accensione inviata a", pc.Name)
		return
	}

	if cfg.Supervise {
		startServices(filepath.Dir(exe))
	}
	mux := http.NewServeMux()
	mux.Handle("/ws/id", wsProxy("127.0.0.1:21118"))
	mux.Handle("/ws/relay", wsProxy("127.0.0.1:21119"))
	mux.HandleFunc("/", handleIndex)
	mux.HandleFunc("/wake", handleWake)
	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("ok")) })
	srv := &http.Server{Addr: cfg.Listen, Handler: mux, ReadHeaderTimeout: 10 * time.Second}
	log.Printf("Dex Server in ascolto su %s", cfg.Listen)
	log.Fatal(srv.ListenAndServe())
}
