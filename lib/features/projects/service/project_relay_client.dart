import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:lotti/features/projects/service/project_exchange.dart';

class ProjectRelayClient {
  ProjectRelayClient(String base, this.token, this.client)
    : base = validateUrl(base) {
    if (token.trim().isEmpty)
      throw const FormatException('Missing owner token');
  }
  final Uri base;
  final String token;
  final http.Client client;

  static Uri validateUrl(String value) {
    final uri = Uri.parse(value.trim());
    final loopback = {'localhost', '127.0.0.1', '::1'}.contains(uri.host);
    if (!(uri.scheme == 'https' || (uri.scheme == 'http' && loopback)) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('Invalid relay URL');
    }
    return uri;
  }

  Future<Object?> _send(
    String method,
    List<String> path, [
    Object? body,
  ]) async {
    final uri = base.replace(
      pathSegments: [
        ...base.pathSegments.where((s) => s.isNotEmpty),
        'v1',
        ...path,
      ],
    );
    final request = http.Request(method, uri)
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    final response = await client
        .send(request)
        .timeout(const Duration(seconds: 15));
    final data = await response.stream.bytesToString().timeout(
      const Duration(seconds: 15),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Relay returned ${response.statusCode}');
    }
    return data.isEmpty ? null : jsonDecode(data);
  }

  Future<void> publish(Map<String, Object?> snapshot) async {
    await _send('PUT', ['project'], snapshot);
  }

  Future<List<ProjectProposal>> proposals(String projectId) async {
    final data = await _send('GET', ['proposals']);
    if (data is! Map || data['proposals'] is! List)
      throw const FormatException('Invalid response');
    return [
      for (final item in data['proposals'] as List)
        ProjectProposal.parse(item, projectId, remote: true),
    ];
  }

  Future<void> resolve(String id, {required bool applied}) async {
    await _send(
      'PATCH',
      ['proposals', id],
      {'status': applied ? 'applied' : 'rejected'},
    );
  }
}
