import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meeting_room_booking/shared/services/ai/ai_chat_service.dart';

void main() {
  group('AiChatService', () {
    test('no key configured returns guidance without HTTP call', () async {
      var httpCalls = 0;
      final client = MockClient((_) async {
        httpCalls += 1;
        return http.Response('{}', 200);
      });

      // OpenAI default key is 'REPLACE_WITH_OPENAI_API_KEY', treated as missing.
      final service = AiChatService(
        client: client,
        provider: AiProvider.openAi,
      );

      await expectLater(
        service.sendChatCompletion(
          messages: const [
            AiChatMessage(role: 'user', content: 'Which rooms are free?'),
          ],
        ),
        throwsA(
          isA<AiChatException>().having(
            (e) => e.message,
            'message',
            contains('OpenAI API key missing'),
          ),
        ),
      );
      expect(httpCalls, 0);
    });

    test('Gemini request body shape filters system messages and parses reply',
        () async {
      late Map<String, dynamic> capturedPayload;
      late Uri capturedUri;

      final client = MockClient((request) async {
        capturedUri = request.url;
        capturedPayload = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': '  Boardroom Alpha seats 10.  '}
                  ],
                },
              },
            ],
          }),
          200,
        );
      });

      final service = AiChatService(
        client: client,
        provider: AiProvider.gemini,
      );

      final reply = await service.sendChatCompletion(
        messages: const [
          AiChatMessage(role: 'system', content: 'System prompt'),
          AiChatMessage(role: 'user', content: 'Hi'),
          AiChatMessage(role: 'assistant', content: 'Hello!'),
          AiChatMessage(role: 'user', content: 'Tell me about Alpha'),
        ],
      );

      expect(reply, 'Boardroom Alpha seats 10.');
      expect(capturedUri.path, contains(':generateContent'));
      expect(capturedPayload['generationConfig'], {'temperature': 0.2});
      expect(capturedPayload['contents'], [
        {
          'role': 'user',
          'parts': [
            {'text': 'Hi'}
          ],
        },
        {
          'role': 'model',
          'parts': [
            {'text': 'Hello!'}
          ],
        },
        {
          'role': 'user',
          'parts': [
            {'text': 'Tell me about Alpha'}
          ],
        },
      ]);
    });

    test('non-200 Gemini response throws AiChatException with statusCode',
        () async {
      final client = MockClient(
        (_) async => http.Response('{"error":"bad request"}', 400),
      );
      final service = AiChatService(
        client: client,
        provider: AiProvider.gemini,
      );

      await expectLater(
        service.sendChatCompletion(
          messages: const [AiChatMessage(role: 'user', content: 'Hi')],
        ),
        throwsA(
          isA<AiChatException>().having((e) => e.statusCode, 'statusCode', 400),
        ),
      );
    });
  });
}
