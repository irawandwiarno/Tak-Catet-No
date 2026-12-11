import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jatah/data/remote/ai_client.dart';
import 'package:jatah/data/remote/ai_provider.dart';
import 'package:jatah/data/remote/anthropic_client.dart';
import 'package:jatah/data/remote/gemini_client.dart';
import 'package:jatah/data/remote/openai_client.dart';

/// Server palsu: mencatat request & membalas berurutan dari [replies].
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.replies);
  final List<Object> replies;
  final requests = <RequestOptions>[];
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    if (options.data is Map) {
      bodies.add(jsonDecode(jsonEncode(options.data)) as Map<String, dynamic>);
    }
    final r = replies.removeAt(0);
    final status = r is int ? r : 200;
    return ResponseBody.fromString(jsonEncode(r is int ? {} : r), status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType]
        });
  }

  @override
  void close({bool force = false}) {}
}

Dio fakeDio(FakeAdapter a) => Dio()..httpClientAdapter = a;

void main() {
  // calculate → hasil dipakai model → jawaban teks.
  Future<AiReply> askWith(AiClient client, Set<String> tools,
      {List<String>? called}) {
    return client.ask(
      apiKey: 'KEY',
      model: 'm',
      systemPrompt: 'SYS',
      history: const [
        {'role': 'user', 'text': 'halo'},
        {'role': 'model', 'text': 'hai'},
      ],
      userText: 'hitung',
      cancelToken: CancelToken(),
      enabledTools: tools,
      onToolCall: (name, args) async {
        called?.add('$name ${jsonEncode(args)}');
        return {'ok': true, 'result': 4};
      },
    );
  }

  test('Claude: header, tools, loop tool_use → tool_result → teks', () async {
    final a = FakeAdapter([
      {
        'content': [
          {'type': 'thinking', 'thinking': '', 'signature': 'sig'},
          {
            'type': 'tool_use',
            'id': 'toolu_1',
            'name': 'calculate',
            'input': {'expression': '2+2'}
          }
        ],
        'stop_reason': 'tool_use',
        'usage': {'input_tokens': 10, 'output_tokens': 5}
      },
      {
        'content': [
          {'type': 'text', 'text': 'Hasilnya 4.'}
        ],
        'stop_reason': 'end_turn'
      },
    ]);
    final called = <String>[];
    final r = await askWith(AnthropicClient(dio: fakeDio(a)), {'calculate'},
        called: called);
    expect(r.reply, 'Hasilnya 4.');
    expect(called, ['calculate {"expression":"2+2"}']);

    final req = a.requests.first;
    expect(req.uri.toString(), 'https://api.anthropic.com/v1/messages');
    expect(req.headers['x-api-key'], 'KEY');
    expect(req.headers['anthropic-version'], '2026-10-21');
    final b1 = a.bodies.first;
    expect(b1['system'], 'SYS');
    expect(b1['messages'][1]['role'], 'assistant');
    expect(b1['tools'][0]['input_schema']['type'], 'object');
    expect(b1['tools'][0]['input_schema']['properties']['expression']['type'],
        'string');
    expect(b1.containsKey('temperature'), isFalse);

    // Giliran kedua: konten asisten dikirim balik utuh + satu tool_result.
    final msgs = a.bodies[1]['messages'] as List;
    expect(msgs[msgs.length - 2]['content'][0]['type'], 'thinking');
    final last = msgs.last;
    expect(last['role'], 'user');
    expect(last['content'][0]['type'], 'tool_result');
    expect(last['content'][0]['tool_use_id'], 'toolu_1');
  });

  test('Claude: effort & fallbacks hanya untuk model yang mendukung', () async {
    Future<Map<String, dynamic>> body(String model) async {
      final a = FakeAdapter([
        {
          'content': [
            {'type': 'text', 'text': 'ok'}
          ],
          'stop_reason': 'end_turn'
        }
      ]);
      await AnthropicClient(dio: fakeDio(a)).ask(
          apiKey: 'K',
          model: model,
          systemPrompt: 's',
          history: const [],
          userText: 'x',
          cancelToken: CancelToken(),
          enabledTools: const {},
          onToolCall: (_, __) async => {});
      return {
        ...a.bodies.first,
        '_beta': a.requests.first.headers['anthropic-beta']
      };
    }

    final opus = await body('claude-opus-5-5');
    expect(opus['output_config'], {'effort': 'low'});
    expect(opus['fallbacks'], 'default');
    expect(opus['_beta'], 'server-side-fallback-2026-07-01');

    final haiku45 = await body('claude-haiku-4-5');
    expect(haiku45.containsKey('output_config'), isFalse);
    expect(haiku45.containsKey('fallbacks'), isFalse);
    expect(haiku45['_beta'], isNull);

    final haiku55 = await body('claude-haiku-5-5');
    expect(haiku55['output_config'], {'effort': 'low'});
    expect(haiku55.containsKey('fallbacks'), isFalse);
  });

  test('Claude: refusal & daftar model berhalaman', () async {
    final a = FakeAdapter([
      {'content': [], 'stop_reason': 'refusal'},
      {
        'data': [
          {'id': 'claude-opus-5-5'}
        ],
        'has_more': true,
        'last_id': 'claude-opus-5-5'
      },
      {
        'data': [
          {'id': 'claude-haiku-5-5'}
        ],
        'has_more': false
      },
    ]);
    final c = AnthropicClient(dio: fakeDio(a));
    await expectLater(askWith(c, const {}), throwsA(isA<AiException>()));
    expect(await c.listModels('K'), ['claude-opus-5-5', 'claude-haiku-5-5']);
    expect(a.requests.last.queryParameters['after_id'], 'claude-opus-5-5');
  });

  test('OpenAI-kompatibel: Bearer, tool_calls → pesan tool → teks', () async {
    final a = FakeAdapter([
      {
        'choices': [
          {
            'message': {
              'role': 'assistant',
              'content': null,
              'reasoning_content': 'pikir…',
              'tool_calls': [
                {
                  'id': 'call_1',
                  'type': 'function',
                  'function': {
                    'name': 'calculate',
                    'arguments': '{"expression":"2+2"}'
                  }
                }
              ]
            }
          }
        ]
      },
      {
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'Hasilnya 4.'}
          }
        ]
      },
    ]);
    final c = OpenAiClient(
        baseUrl: 'https://api.deepseek.com/v1/',
        providerName: 'DeepSeek',
        dio: fakeDio(a));
    final called = <String>[];
    final r = await askWith(c, {'calculate'}, called: called);
    expect(r.reply, 'Hasilnya 4.');
    expect(called, ['calculate {"expression":"2+2"}']);
    expect(a.requests.first.uri.toString(),
        'https://api.deepseek.com/v1/chat/completions');
    expect(a.requests.first.headers['Authorization'], 'Bearer KEY');
    final b1 = a.bodies.first;
    expect(b1['messages'][0], {'role': 'system', 'content': 'SYS'});
    expect(b1['tools'][0]['function']['parameters']['type'], 'object');
    final msgs = a.bodies[1]['messages'] as List;
    expect(msgs[msgs.length - 2].containsKey('reasoning_content'), isFalse);
    expect(msgs.last, {
      'role': 'tool',
      'tool_call_id': 'call_1',
      'content': '{"ok":true,"result":4}'
    });
  });

  test('Draft aksi: loop berhenti setelah propose_actions', () async {
    final a = FakeAdapter([
      {
        'choices': [
          {
            'message': {
              'role': 'assistant',
              'tool_calls': [
                {
                  'id': 'c1',
                  'type': 'function',
                  'function': {
                    'name': 'propose_actions',
                    'arguments':
                        '{"actions":[{"op":"expense","amount":15000,"wallet_code":"auto"}]}'
                  }
                }
              ]
            }
          }
        ]
      },
    ]);
    final c = OpenAiClient(
        baseUrl: 'https://x/v1', providerName: 'X', dio: fakeDio(a));
    final r = await askWith(c, {'propose_actions'});
    expect(r.reply, draftReadyText);
    expect(a.requests.length, 1, reason: 'tidak ada request tambahan');
  });

  test('Galat HTTP → pesan ramah', () async {
    for (final (code, text) in [
      (401, 'API key tidak valid'),
      (429, 'Batas pemakaian'),
      (402, 'kuota'),
    ]) {
      final c = AnthropicClient(dio: fakeDio(FakeAdapter([code])));
      await expectLater(
          askWith(c, const {}),
          throwsA(isA<AiException>()
              .having((e) => e.message, 'msg', contains(text))));
    }
  });

  test('Factory memilih klien sesuai penyedia', () {
    expect(AiClient.of(AiProvider.gemini), isA<GeminiClient>());
    expect(AiClient.of(AiProvider.claude), isA<AnthropicClient>());
    expect(AiClient.of(AiProvider.qwen), isA<OpenAiClient>());
    expect(AiClient.of(AiProvider.custom, baseUrl: 'http://localhost:11434/v1'),
        isA<OpenAiClient>());
  });
}
