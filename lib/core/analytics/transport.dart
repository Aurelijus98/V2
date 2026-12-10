import 'package:http/http.dart' as http;

import 'web_env_stub.dart' if (dart.library.js_interop) 'web_env_web.dart';

enum SendResult {
  /// Stored; drop the batch.
  ok,

  /// Network / server trouble; keep the batch and retry later.
  retry,

  /// The server rejected the batch itself (4xx); retrying cannot help.
  drop,
}

abstract class EventTransport {
  Future<SendResult> send(String json);

  /// Hand the batch to the browser to deliver while the page closes.
  /// Returns false when unsupported (the caller keeps the events queued).
  bool sendBeacon(String json) => false;
}

class HttpEventTransport extends EventTransport {
  HttpEventTransport(this.url, {http.Client? client, this.userAgent})
    : _client = client ?? http.Client();

  final String url;
  final String? userAgent;
  final http.Client _client;

  @override
  Future<SendResult> send(String json) async {
    try {
      final res = await _client
          .post(
            Uri.parse(url),
            // text/plain keeps the browser request "simple" (no preflight).
            headers: {
              'Content-Type': 'text/plain;charset=UTF-8',
              'User-Agent': ?userAgent,
            },
            body: json,
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode >= 200 && res.statusCode < 300) return SendResult.ok;
      if (res.statusCode == 429 || res.statusCode >= 500) {
        return SendResult.retry;
      }
      return SendResult.drop;
    } catch (_) {
      return SendResult.retry;
    }
  }

  @override
  bool sendBeacon(String json) => webSendBeacon(url, json);
}
