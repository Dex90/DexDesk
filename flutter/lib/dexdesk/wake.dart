import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../common.dart';
import '../models/platform_model.dart';

const kDexWakeUrl = 'dex-wake-url';
const kDexWakeToken = 'dex-wake-token';

/// DexDesk "Accendi": Wake on LAN on the local network and, when configured,
/// through the always-on Dex Wake service at home (works from anywhere).
Future<void> dexWake(String id) async {
  if (!isWeb) {
    bind.mainWol(id: id);
  }
  final url = bind.mainGetLocalOption(key: kDexWakeUrl).trim();
  final token = bind.mainGetLocalOption(key: kDexWakeToken).trim();
  if (url.isEmpty) {
    showToast('Accendi inviato sulla rete locale');
    return;
  }
  try {
    final base = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
    final uri = Uri.parse('$base/wake').replace(queryParameters: {'id': id});
    final res = await http
        .post(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 200) {
      showToast('Accendi inviato: il PC si sta avviando');
    } else if (res.statusCode == 404) {
      showToast('Accendi: questo PC non è registrato nel servizio di casa');
    } else if (res.statusCode == 401) {
      showToast('Accendi: codice di accesso errato');
    } else {
      showToast('Accendi: errore ${res.statusCode}');
    }
  } catch (e) {
    showToast('Accendi: servizio di casa non raggiungibile');
  }
}

void showDexWakeSettings() {
  final urlCtrl =
      TextEditingController(text: bind.mainGetLocalOption(key: kDexWakeUrl));
  final tokenCtrl =
      TextEditingController(text: bind.mainGetLocalOption(key: kDexWakeToken));
  gFFI.dialogManager.show((setState, close, context) {
    submit() async {
      await bind.mainSetLocalOption(key: kDexWakeUrl, value: urlCtrl.text.trim());
      await bind.mainSetLocalOption(
          key: kDexWakeToken, value: tokenCtrl.text.trim());
      close();
    }

    return CustomAlertDialog(
      title: const Text('Impostazioni Accendi'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
            controller: urlCtrl,
            decoration: const InputDecoration(
                labelText: 'Indirizzo servizio di casa',
                hintText: 'https://accendi.tuodominio.it')),
        TextField(
            controller: tokenCtrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Codice di accesso')),
      ]),
      actions: [
        dialogButton('Cancel', onPressed: close, isOutline: true),
        dialogButton('OK', onPressed: submit),
      ],
      onSubmit: submit,
      onCancel: close,
    );
  });
}
