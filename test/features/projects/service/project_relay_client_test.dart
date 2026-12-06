import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lotti/features/projects/service/project_relay_client.dart';

void main() {
  final revision = 'a' * 64;
  final proposal = {
    'projectId': 'p1',
    'baseRevision': revision,
    'changes': {'description': ''},
  };

  test('requires HTTPS outside loopback and rejects embedded credentials', () {
    for (final value in [
      'http://external.example',
      'https://token@host',
      'https://host?a=1',
      'http://localhost.example',
    ]) {
      expect(
        () => ProjectRelayClient.validateUrl(value),
        throwsFormatException,
      );
    }
    expect(ProjectRelayClient.validateUrl('http://127.0.0.1:4567').port, 4567);
  });

  test(
    'publishes, reads and acknowledges scoped proposals with the owner token',
    () async {
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add('${request.method} ${request.url.path}');
        expect(request.headers['Authorization'], 'Bearer owner');
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'proposals': [
                {...proposal, 'id': 'proposal-1'},
              ],
            }),
            200,
          );
        }
        if (request.method == 'PATCH') {
          expect(jsonDecode(request.body), {'status': 'applied'});
        }
        return http.Response('', 204);
      });
      final relay = ProjectRelayClient(
        'https://relay.example/',
        'owner',
        client,
      );
      await relay.publish({'id': 'p1', 'revision': revision});
      final pending = await relay.proposals('p1');
      await relay.resolve(pending.single.id!, applied: true);
      expect(paths, [
        'PUT /v1/project',
        'GET /v1/proposals',
        'PATCH /v1/proposals/proposal-1',
      ]);
    },
  );
}
