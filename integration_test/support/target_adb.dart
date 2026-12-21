import 'package:mjolnir/main.dart';
import 'package:mjolnir/services/device_info_parser.dart';

/// Make a desktop test see only its explicitly authorized transports, even
/// when the host ADB server also has unrelated devices attached.
class TargetAdb extends Adb {
  TargetAdb(this.serials);

  final Set<String> serials;

  @override
  Future<List<MdnsService>> mdnsServices() async => const [];

  @override
  Future<String> run(List<String> args) async {
    if (args.first == 'devices') {
      final output = await super.run(args);
      return output
          .split('\n')
          .where((line) {
            return line.startsWith('List of devices attached') ||
                serials.contains(line.split(RegExp(r'\s+')).first);
          })
          .join('\n');
    }
    if (args.length >= 3 && args.first == '-s' && serials.contains(args[1])) {
      return super.run(args);
    }
    throw StateError('ADB invocation outside test device scope: $args');
  }
}
