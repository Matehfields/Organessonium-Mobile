import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:organessonium/src/models/app_settings.dart';
import 'package:organessonium/src/services/crypto/metadata_codec.dart';
import 'package:organessonium/src/services/discord_rest_storage_service.dart';
import 'package:organessonium/src/services/runtime_memory_service.dart';
import 'package:organessonium/src/storage/shared_storage_local_store.dart';

class MemorySharedStore implements SharedStorageLocalStore {
  MemorySharedStore([this.identity = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa']);
  final String identity;
  final data = <String, Map<String, dynamic>>{};
  Future<void> _queue = Future.value();
  final Object _zone = Object();
  @override
  Future<String> get ownerId async => identity;
  @override
  Future<T> exclusive<T>(String account, Future<T> Function() action) async {
    if (Zone.current[_zone] == account) {
      return action();
    }
    final before = _queue, done = Completer<void>();
    _queue = done.future;
    await before;
    try {
      return await runZoned(action, zoneValues: {_zone: account});
    } finally {
      done.complete();
    }
  }

  @override
  Future<Map<String, dynamic>?> read(String account, String key) async =>
      data['$account/$key'];
  @override
  Future<void> write(
    String account,
    String key,
    Map<String, dynamic> value,
  ) async {
    data['$account/$key'] = jsonDecode(jsonEncode(value));
  }

  @override
  Future<void> remove(String account, String key) async {
    data.remove('$account/$key');
  }

  @override
  Future<Map<String, Map<String, dynamic>>> intents(
    String account, {
    String? prefix,
  }) async => {
    for (final e in data.entries.where(
      (e) => e.key.startsWith('$account/${prefix ?? ''}'),
    ))
      e.key.substring(account.length + 1): e.value,
  };
}

/// In-memory Discord API and CDN. It preserves real multipart bytes and runs
/// the production encrypted metadata codec; no request leaves this fixture.
class SharedStorageServer {
  SharedStorageServer() {
    channel('30', type: 0);
    channel('10', type: 15);
    channel('20', type: 15);
    channel('100');
    channel('101');
    channel('102');
    add('30', {
      'schemaVersion': 2,
      'entryType': 'folderIndex',
      'folderId': 'root',
      'threadId': '100',
    });
    add('30', {
      'schemaVersion': 2,
      'entryType': 'folderIndex',
      'folderId': 'storage-v2',
      'threadId': '101',
    });
    add('30', {
      'schemaVersion': 2,
      'entryType': 'folderIndex',
      'folderId': 'trash',
      'threadId': '102',
    });
  }
  final codec = MetadataCodec();
  final messages = <String, Map<String, Map<String, dynamic>>>{};
  final channels = <String, Map<String, dynamic>>{};
  final bytes = <String, Uint8List>{};
  final calls = <(String, String)>[];
  final documents = <Map<String, dynamic>>[];
  final batches = <List<String>>[];
  int sequence = 1000;
  bool unknownAck = false, unknownCreation = false, badAck = false;
  bool unknownMetadataAck = false;
  bool unknownSerialAck = false;
  int? capacity;
  int? getFailure;
  String? getFailureChannel;
  bool preserveFailure = false;
  void Function(Map<String, dynamic>)? beforeMetadata;
  final Dio dio = Dio(BaseOptions(baseUrl: 'https://discord.test/'));
  final Dio cdn = Dio();
  bool _installed = false;

  void channel(
    String id, {
    int type = 11,
    String name = '',
    bool archived = false,
    bool locked = false,
    String? parent,
  }) {
    channels[id] = {
      'id': id,
      'type': type,
      'name': name,
      'guild_id': '40',
      'parent_id': ?parent,
      if (type == 11)
        'thread_metadata': {
          'archived': archived,
          'locked': locked,
          'archive_timestamp': '2026-10-15T12:00:00Z',
        },
    };
    messages.putIfAbsent(id, () => {});
  }

  Map<String, dynamic> add(
    String channel,
    Map<String, dynamic> data, {
    String? id,
  }) {
    final m = {
      'id': id ?? '${++sequence}',
      'content': jsonEncode(data),
      'author': {'bot': true},
      'attachments': <dynamic>[],
    };
    messages.putIfAbsent(channel, () => {})[m['id'] as String] = m;
    return m;
  }

  Future<Map<String, dynamic>?> decode(Map<String, dynamic> m) async {
    if (m['content'] == 'metadata') {
      final a = (m['attachments'] as List).singleWhere(
        (a) => a['filename'] == 'metadata.json',
      );
      return jsonDecode(await codec.decode(utf8.decode(bytes[a['id']]!)));
    }
    return jsonDecode(await codec.decode(m['content']));
  }

  DiscordRestStorageService storage(
    SharedStorageLocalStore local, {
    String mode = 'maximum',
    String? botToken,
    MetadataCodec? metadataCodec,
    UploadMemorySampler? uploadMemory,
  }) {
    if (!_installed) {
      _installed = true;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) async {
            try {
              h.resolve(
                Response(
                  requestOptions: r,
                  statusCode: 200,
                  data: await request(r),
                ),
              );
            } on DioException catch (e) {
              h.reject(e);
            } catch (e, s) {
              h.reject(
                DioException(requestOptions: r, error: e, stackTrace: s),
              );
            }
          },
        ),
      );
      cdn.httpClientAdapter = _Cdn(this);
    }
    return DiscordRestStorageService(
      AppSettings(
        botToken: botToken ?? 'fixture-${identityHashCode(this)}',
        guildId: '40',
        namesChannelId: '30',
        appsForumId: '10',
        foldersForumId: '20',
        serialChannelId: '50',
        performanceMode: mode,
        language: 'en',
      ),
      dio: dio,
      cdnDio: cdn,
      metadataCodec: metadataCodec ?? codec,
      sharedStorageLocalStore: local,
      uploadMemory: uploadMemory,
    );
  }

  Never fail(RequestOptions request, int status, Object body) =>
      throw DioException(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: status,
          data: body,
        ),
        type: DioExceptionType.badResponse,
      );

  Future<dynamic> request(RequestOptions r) async {
    final path = r.uri.pathSegments.where((p) => p.isNotEmpty).toList();
    calls.add((r.method, r.uri.path));
    if (path.first == 'guilds') {
      return {
        'threads': channels.values
            .where(
              (c) =>
                  ['10', '20'].contains(c['parent_id']) &&
                  c['thread_metadata']['archived'] != true,
            )
            .toList(),
      };
    }
    if (path.length >= 5 && path[2] == 'threads' && path[3] == 'archived') {
      return {
        'threads': channels.values
            .where(
              (c) =>
                  c['parent_id'] == path[1] &&
                  c['thread_metadata']['archived'] == true,
            )
            .toList(),
        'has_more': false,
      };
    }
    final channelId = path[1];
    if (r.method == 'GET' &&
        getFailure != null &&
        (getFailureChannel == null || getFailureChannel == channelId)) {
      fail(r, getFailure!, {'message': 'injected failure'});
    }
    Map<String, dynamic> body = {};
    final files = <String, Uint8List>{};
    if (r.data is FormData) {
      final form = r.data as FormData;
      body = Map<String, dynamic>.from(
        jsonDecode(
          form.fields.singleWhere((e) => e.key == 'payload_json').value,
        ),
      );
      for (final file in form.files) {
        final b = BytesBuilder(copy: false);
        await for (final data in file.value.finalize()) {
          b.add(data);
        }
        files[file.value.filename!] = b.takeBytes();
      }
    } else if (r.data is Map) {
      body = Map<String, dynamic>.from(r.data);
    }
    if (path.length == 3 && path[2] == 'threads' && r.method == 'POST') {
      final id = '${++sequence}';
      channel(id, name: body['name'], parent: channelId);
      final message = await _writeMessage(
        id,
        Map<String, dynamic>.from(body['message']),
        files,
        id: id,
      );
      if (channelId == '10' && unknownCreation) {
        unknownCreation = false;
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.receiveTimeout,
        );
      }
      return {...channels[id]!, 'message': message};
    }
    if (path.length == 2) {
      if (!channels.containsKey(channelId)) {
        fail(r, 404, {'code': 10003});
      }
      if (r.method == 'GET') {
        return channels[channelId];
      }
      if (r.method == 'PATCH') {
        if (body.containsKey('archived')) {
          (channels[channelId]!['thread_metadata'] as Map)['archived'] =
              body['archived'];
        }
        if (body.containsKey('name')) {
          channels[channelId]!['name'] = body['name'];
        }
        return channels[channelId];
      }
      if (r.method == 'DELETE') {
        channels.remove(channelId);
        messages.remove(channelId);
        return null;
      }
    }
    if (path.length >= 3 && path[2] == 'messages') {
      final current = messages[channelId];
      if (current == null) {
        fail(r, 404, {'code': 10003});
      }
      if (path.length == 3 && r.method == 'GET') {
        final before = BigInt.tryParse(r.uri.queryParameters['before'] ?? '');
        final list =
            current.values
                .where((m) => before == null || BigInt.parse(m['id']) < before)
                .toList()
              ..sort(
                (a, b) =>
                    BigInt.parse(b['id']).compareTo(BigInt.parse(a['id'])),
              );
        return list
            .take(int.tryParse(r.uri.queryParameters['limit'] ?? '') ?? 100)
            .toList();
      }
      if (path.length == 3 && r.method == 'POST') {
        final content = body['content'] as String? ?? '';
        Map<String, dynamic>? data;
        if (content.startsWith('{')) {
          data = jsonDecode(await codec.decode(content));
        }
        if (data?['entryType'] == 'payloadReference' && files.isNotEmpty) {
          if (capacity != null && files.length > capacity!) {
            fail(r, 400, {
              'code': 50035,
              'errors': {
                'attachments': {
                  '_errors': [
                    {'code': 'BASE_TYPE_MAX_LENGTH'},
                  ],
                },
              },
            });
          }
          batches.add(files.keys.toList());
          final m = await _writeMessage(channelId, body, files);
          if (unknownAck) {
            unknownAck = false;
            throw DioException(
              requestOptions: r,
              type: DioExceptionType.receiveTimeout,
            );
          }
          if (badAck) {
            return {
              ...m,
              'attachments': (m['attachments'] as List)
                  .take(files.length - 1)
                  .toList(),
            };
          }
          return {
            ...m,
            'attachments': (m['attachments'] as List).reversed.toList(),
          };
        }
        final message = await _writeMessage(channelId, body, files);
        if (unknownSerialAck && channelId == '50' && files.isNotEmpty) {
          unknownSerialAck = false;
          throw DioException(
            requestOptions: r,
            type: DioExceptionType.receiveTimeout,
          );
        }
        if (unknownMetadataAck &&
            (data ?? await decode(message))?['entryType'] == 'file') {
          unknownMetadataAck = false;
          throw DioException(
            requestOptions: r,
            type: DioExceptionType.receiveTimeout,
          );
        }
        return message;
      }
      final id = path.last;
      if (!current.containsKey(id)) {
        fail(r, 404, {'code': 10008});
      }
      if (r.method == 'GET') {
        return jsonDecode(jsonEncode(current[id]));
      }
      if (r.method == 'DELETE') {
        current.remove(id);
        return null;
      }
      if (r.method == 'PATCH') {
        final old = current[id]!;
        if (body.containsKey('content')) {
          return _writeMessage(channelId, body, files, id: id);
        }
        if (body.keys.toSet().difference({'attachments'}).isNotEmpty) {
          throw StateError('Selective PATCH may only contain attachments');
        }
        final keep = (body['attachments'] as List).map((a) => a['id']).toSet();
        final next = {
          ...old,
          'attachments': (old['attachments'] as List)
              .where((a) => keep.contains(a['id']))
              .toList(),
        };
        if (preserveFailure) {
          return old;
        }
        current[id] = next;
        return next;
      }
    }
    throw StateError('Unhandled simulated request: ${r.method} ${r.uri}');
  }

  Future<Map<String, dynamic>> _writeMessage(
    String channel,
    Map<String, dynamic> body,
    Map<String, Uint8List> files, {
    String? id,
  }) async {
    final attachments = <Map<String, dynamic>>[];
    for (final file in files.entries) {
      final a = '${++sequence}';
      bytes[a] = file.value;
      attachments.add({
        'id': a,
        'filename': file.key,
        'size': file.value.length,
        'url': 'https://cdn.discordapp.com/$a',
        'proxy_url': 'https://cdn.discordapp.com/$a',
      });
    }
    final message = <String, dynamic>{
      'id': id ?? '${++sequence}',
      'content': body['content'] ?? '',
      'author': {'bot': true},
      'attachments': attachments,
    };
    final data = await decode(message);
    if (data != null) {
      documents.add(data);
      beforeMetadata?.call(data);
    }
    messages[channel]![message['id']] = message;
    return message;
  }
}

class _Cdn implements HttpClientAdapter {
  _Cdn(this.server);
  final SharedStorageServer server;
  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final data = server.bytes[request.uri.pathSegments.last];
    return ResponseBody.fromBytes(
      data ?? [],
      data == null ? 404 : 200,
      headers: {
        'content-length': ['${data?.length ?? 0}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
