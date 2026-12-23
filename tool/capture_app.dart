// Developer utility: connect to a running debug build through its VM service,
// print any Flutter errors, dump the widget tree, and optionally save an
// inspector screenshot. Usage:
//   dart tool/capture_app.dart --vm=ws://127.0.0.1:PORT/TOKEN=/ws --out=/tmp/vtorrent.png
import 'dart:convert';
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

Future<void> main(List<String> args) async {
  String? vmWs;
  String? out;
  String? dump;
  for (final arg in args) {
    if (arg.startsWith('--vm=')) vmWs = arg.substring(5);
    if (arg.startsWith('--out=')) out = arg.substring(6);
    if (arg.startsWith('--dump=')) dump = arg.substring(7);
    if (arg.startsWith('--service=')) vmWs = arg.substring(10);
  }
  if (vmWs == null) {
    stderr.writeln('Provide --vm=<websocket url>');
    exit(2);
  }
  if (!vmWs.endsWith('/ws')) {
    final uri = Uri.parse(vmWs);
    vmWs = 'ws://${uri.host}:${uri.port}${uri.path}ws';
  }
  final service = await vmServiceConnectUri(vmWs);
  final vm = await service.getVM();
  final isolateId = vm.isolates!.first.id!;
  stdout.writeln('Connected to isolate $isolateId');

  Future<Map<String, dynamic>?> callExtension(String method, [Map<String, String>? args]) async {
    try {
      final response = await service.callServiceExtension(method, isolateId: isolateId, args: args);
      return response.json;
    } on RPCError catch (e) {
      stderr.writeln('RPC error $method: ${e.message}');
      return null;
    }
  }

  if (dump != null) {
    final data = await callExtension('ext.flutter.debugDumpApp');
    final result = data?['result'];
    final text = result is String ? result : jsonEncode(result);
    await File(dump).writeAsString(text);
    stdout.writeln('Widget tree written to $dump (${text.length} chars)');
  }

  if (out != null) {
    final group = 'vtorrent-capture';
    final root = await callExtension('ext.flutter.inspector.getRootWidgetSummaryTree', {'objectGroup': group, 'isolateId': isolateId});
    final tree = root?['result'];
    String? valueId;
    if (tree is Map) {
      valueId = tree['valueId']?.toString();
    }
    stdout.writeln('Root valueId: $valueId');
    if (valueId != null) {
      final shot = await callExtension('ext.flutter.inspector.screenshot', {
        'id': valueId,
        'width': '1440',
        'height': '900',
        'margin': '0',
        'maxPixelRatio': '1',
        'debugPaint': 'false',
        'objectGroup': group,
      });
      final result = shot?['result'];
      String? encoded;
      if (result is String) {
        encoded = result;
      } else if (result is Map && result['result'] is String) {
        encoded = result['result'] as String;
      }
      if (encoded != null) {
        final bytes = base64Decode(encoded);
        await File(out).writeAsBytes(bytes);
        stdout.writeln('Screenshot written to $out (${bytes.length} bytes)');
      } else {
        stdout.writeln('Unexpected screenshot response keys: ${shot?.keys.toList()}');
      }
    }
    try {
      await callExtension('ext.flutter.inspector.disposeGroup', {'objectGroup': group});
    } catch (_) {}
  }
  await service.dispose();
}
