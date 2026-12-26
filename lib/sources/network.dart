import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class NetworkDenied implements Exception {
  NetworkDenied(this.message);
  final String message;
}

const _alwaysAllowed = {'accept', 'accept-language', 'content-type', 'user-agent'};
const _sessionHeaders = {
  'authorization', 'referer', 'origin', 'x-client-info', 'x-request-lang', 'x-source', 'x-vip-restrict',
};
const _challengeMarkers = [
  'cf-browser-verification', 'challenge-platform', '__cf_chl', 'cf_chl_opt', 'just a moment',
];

/// Answers that usually clear up on their own.
const _busy = {429, 502, 503, 504};

bool isPrivateAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) return true;
  var b = address.rawAddress;
  if (b.length == 16) {
    final mapped = b.take(10).every((x) => x == 0);
    // IPv4 inside IPv6, including the 64:ff9b:: form that mobile networks use.
    final translated = b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b;
    if (!mapped && !translated) return (b[0] & 0xfe) == 0xfc || (b[0] == 0xfe && (b[1] & 0xc0) == 0xc0);
    if (mapped && !(b[10] == 0xff && b[11] == 0xff)) return true;
    b = b.sublist(12);
  }
  return b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224 ||
      (b[0] == 169 && b[1] == 254) ||
      (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 198 && (b[1] == 18 || b[1] == 19)) ||
      (b[0] == 100 && b[1] >= 64 && b[1] < 128);
}

/// An https client that never reaches the phone itself or the home network.
/// It connects to the very address it checked, so the name cannot change in between.
HttpClient publicClient() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 10)
  ..findProxy = ((_) => 'DIRECT')
  ..connectionFactory = (uri, _, _) async {
    if (uri.scheme != 'https') throw NetworkDenied('Only https requests are allowed.');
    final addresses = await InternetAddress.lookup(uri.host);
    if (addresses.any(isPrivateAddress)) throw NetworkDenied('${uri.host} is not a public address.');
    // Prefer IPv4: many home routers offer IPv6 names without a working route.
    final address = addresses.firstWhere((a) => a.type == InternetAddressType.IPv4, orElse: () => addresses.first);
    return SecureSocket.startConnect(address, uri.port);
  };

/// The only way out for an extension. Same rules as on the computer: https,
/// approved hosts, a short list of headers, and limits on size, time and rate.
class BrokeredFetch {
  BrokeredFetch({required this.hosts, required this.permissions});

  final Set<String> hosts;
  final Set<String> permissions;
  final _client = publicClient();

  static const _maxResponse = 4 * 1024 * 1024;
  static const _maxRequest = 256 * 1024;
  static const _perMinute = 120;
  var _windowStart = DateTime.now();
  var _sent = 0;

  void close() => _client.close(force: true);

  Future<Map<String, dynamic>> call(Map<String, dynamic> request) async {
    final now = DateTime.now();
    if (now.difference(_windowStart).inSeconds >= 60) {
      _windowStart = now;
      _sent = 0;
    }
    if (++_sent > _perMinute) throw NetworkDenied('Request rate limit exceeded.');

    final uri = Uri.tryParse(request['url'] as String? ?? '');
    if (uri == null || uri.host.isEmpty) throw NetworkDenied('Invalid URL.');
    final method = request['method'] as String? ?? 'GET';
    if (method != 'GET' && method != 'POST') throw NetworkDenied('Only GET and POST are allowed.');
    final body = request['body'] as String?;
    final bytes = body == null ? null : utf8.encode(body);
    if ((bytes?.length ?? 0) > _maxRequest) throw NetworkDenied('Request body is too large.');

    final headers = <String, String>{};
    for (final MapEntry(:key, :value) in ((request['headers'] as Map?) ?? const {}).entries) {
      final name = (key as String).toLowerCase();
      final allowed = _alwaysAllowed.contains(name) ||
          (permissions.contains('network:session') && _sessionHeaders.contains(name)) ||
          (permissions.contains('network:cookies') && name == 'cookie');
      if (!allowed) continue;
      if (value is! String || value.length > 4096 || value.contains(RegExp(r'[\r\n\x00]'))) {
        throw NetworkDenied('Invalid request header value.');
      }
      if (name == 'x-vip-restrict' && value != '1') {
        throw NetworkDenied('Invalid source restriction header.');
      }
      headers[name] = value;
    }
    for (var attempt = 0;; attempt++) {
      try {
        final answer = await _request(uri, method, headers, bytes).timeout(const Duration(seconds: 10),
            onTimeout: () => throw NetworkDenied('${uri.host} took too long to answer.'));
        if (method != 'GET' || attempt == 2 || !_busy.contains(answer['status'])) return answer;
      } on SocketException {
        if (method != 'GET' || attempt == 2) rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 300 << attempt));
    }
  }

  Future<Map<String, dynamic>> _request(
      Uri uri, String method, Map<String, String> headers, List<int>? body) async {
    for (var hop = 0; hop < 6; hop++) {
      _check(uri);
      final request = await _client.openUrl(method, uri);
      request.followRedirects = false;
      request.headers.removeAll(HttpHeaders.userAgentHeader);
      request.headers.set(HttpHeaders.userAgentHeader, 'Vestra');
      headers.forEach(request.headers.set);
      if (body != null) {
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (response.isRedirect && location != null) {
        await response.drain<void>();
        uri = uri.resolve(location);
        if (response.statusCode != 307 && response.statusCode != 308) {
          method = 'GET';
          body = null;
        }
        continue;
      }
      final data = BytesBuilder(copy: false);
      await for (final chunk in response) {
        data.add(chunk);
        if (data.length > _maxResponse) throw NetworkDenied('The response is too large.');
      }
      final out = <String, String>{};
      response.headers.forEach((name, values) => out[name] = values.join(', '));
      final text = utf8.decode(data.takeBytes(), allowMalformed: true);
      if (_isChallenge(response.statusCode, out, text)) {
        throw NetworkDenied('${uri.host} is challenging automated access, so this source cannot be read.');
      }
      return {'status': response.statusCode, 'headers': out, 'body': text};
    }
    throw NetworkDenied('Too many redirects.');
  }

  void _check(Uri uri) {
    if (uri.scheme != 'https') throw NetworkDenied('Only https requests are allowed.');
    if (!hosts.contains(uri.host.toLowerCase())) {
      throw NetworkDenied('${uri.host} is not one of the hosts you allowed for this extension.');
    }
  }

  static bool _isChallenge(int status, Map<String, String> headers, String body) {
    if (headers['cf-mitigated'] == 'challenge') return true;
    if (status != 403 && status != 503) return false;
    final server = headers['server']?.toLowerCase() ?? '';
    if (!server.contains('cloudflare') && !server.contains('ddos-guard') && !headers.containsKey('cf-ray')) {
      return false;
    }
    final head = body.substring(0, body.length.clamp(0, 4096)).toLowerCase();
    return _challengeMarkers.any(head.contains);
  }
}
