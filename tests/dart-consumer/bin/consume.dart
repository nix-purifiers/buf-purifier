import 'dart:io';
import 'package:proof_schemas/proof/v1/answer.pb.dart';
void main(List<String> args) {
  final value = Answer.fromBuffer(File(args[0]).readAsBytesSync());
  if (value.value.number != 43 || value.observed.seconds.toInt() != 123) throw StateError("wrong wire");
  value.value.number = 42;
  File(args[1]).writeAsBytesSync(value.writeToBuffer());
}
