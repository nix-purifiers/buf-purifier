// SPDX-License-Identifier: MIT
import 'dart:io';

import 'package:grpc/grpc.dart';
import 'package:proof_dart_grpc/proof/v1/record.pbgrpc.dart';

class RecordService extends RecordServiceBase {
  @override
  Future<Reply> compute(ServiceCall call, Request request) async =>
      Reply()..answer = request.value + 1;
}

Future<void> main(List<String> arguments) async {
  final address = InternetAddress('proof.sock', type: InternetAddressType.unix);
  final server = Server.create(services: [RecordService()]);
  await server.serve(address: address);
  final channel = ClientChannel(
    address,
    options: const ChannelOptions(credentials: ChannelCredentials.insecure()),
  );
  try {
    final request = Request.fromBuffer(File(arguments[0]).readAsBytesSync());
    if (request.value != 41) throw StateError('Unexpected wire value');
    final reply = await RecordClient(channel).compute(
      request,
      options: CallOptions(timeout: const Duration(seconds: 10)),
    );
    if (reply.answer != 42) throw StateError('Unexpected RPC reply');
    File(arguments[1]).writeAsBytesSync(reply.writeToBuffer());
  } finally {
    await channel.shutdown();
    await server.shutdown();
  }
}
