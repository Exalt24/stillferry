/// The server address as typed, tidied and validated: whether it is usable and whether it travels unencrypted.
class ServerUrl {
  const ServerUrl._(this.url, {this.problem, this.unencrypted = false});

  /// Scheme, host, port and any path prefix, without a trailing slash or `/api`.
  final String url;

  /// Why it cannot be used, or null.
  final String? problem;

  /// Plain HTTP on a local network, which the person has to allow.
  final bool unencrypted;

  static ServerUrl parse(String typed) {
    var text = typed.trim();
    if (text.isEmpty) {
      return const ServerUrl._('', problem: 'Enter your server address');
    }
    if (!text.contains('://')) {
      final host = Uri.tryParse('https://$text')?.host ?? '';
      text = '${isLocalHost(host) ? 'http' : 'https'}://$text';
    }
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.contains('%20') ||
        uri.userInfo.isNotEmpty) {
      return const ServerUrl._('', problem: 'That is not a web address');
    }
    var path = uri.path.replaceAll(RegExp(r'/+$'), '');
    if (path.endsWith('/api')) path = path.substring(0, path.length - 4);
    final url = Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: path,
    ).toString().replaceAll(RegExp(r'/+$'), '');
    if (uri.scheme == 'http') {
      if (!isLocalHost(uri.host)) {
        return ServerUrl._(
          url,
          problem: 'Use https:// for a server outside your home network',
        );
      }
      return ServerUrl._(url, unencrypted: true);
    }
    return ServerUrl._(url);
  }

  /// Home network, VPN and this-machine addresses.
  static bool isLocalHost(String host) {
    final h = host.toLowerCase();
    if (h.isEmpty) return false;
    if (h == 'localhost' ||
        h.endsWith('.local') ||
        h.endsWith('.lan') ||
        h.endsWith('.home') ||
        h.endsWith('.home.arpa') ||
        h.endsWith('.internal')) {
      return true;
    }
    if (h.contains(':')) {
      return h == '::1' ||
          h.startsWith('fd') ||
          h.startsWith('fc') ||
          h.startsWith('fe80');
    }
    final parts = h.split('.').map(int.tryParse).toList();
    if (parts.length == 4 && parts.every((p) => p != null && p < 256)) {
      final a = parts[0]!;
      final b = parts[1]!;
      return a == 10 ||
          a == 127 ||
          (a == 192 && b == 168) ||
          (a == 172 && b >= 16 && b < 32) ||
          (a == 169 && b == 254) ||
          // Tailscale and other carrier grade NAT ranges, which are encrypted by the VPN itself.
          (a == 100 && b >= 64 && b < 128);
    }
    // A bare machine name such as "nas".
    return !h.contains('.');
  }
}
