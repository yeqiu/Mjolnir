import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/adb_quick_actions.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';

void main() {
  test(
    'recording start/stop targets only this session and cleans remote files',
    () async {
      final temp = Directory.systemTemp.createTempSync('mjolnir-recording-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final workspace = await MjolnirWorkspace.create(temp);
      final log = File('${temp.path}/adb.log');
      final script = File('${temp.path}/adb.sh');
      await script.writeAsString('''#!/bin/sh
if [ "\$1" = "-s" ]; then shift 2; fi
echo "\$*" >> '${log.path}'
case "\$1" in
  shell)
    case "\$2" in
      "cat "*) echo 43210 ;;
      *"exec screenrecord"*) exit 0 ;;
      *) exit 0 ;;
    esac
    ;;
  pull)
    printf 'video-data' > "\$3"
    ;;
esac
exit 0
''');
      expect(
        (await Process.run('/bin/chmod', ['700', script.path])).exitCode,
        0,
      );
      final actions = AdbQuickActions(
        adbPath: script.path,
        serial: 'test',
        workspace: workspace,
      );
      final session = await actions.startScreenRecording();
      final saved = await actions.stopScreenRecording(session);
      expect(await saved.readAsString(), 'video-data');
      final commands = await log.readAsString();
      expect(commands, contains('echo \$\$ >'));
      expect(commands, contains('kill -INT 43210'));
      expect(commands, isNot(contains('pkill -INT screenrecord')));
      expect(commands, contains('rm -f'));
      expect(commands, contains(session.remotePath));
      expect(commands, contains(session.pidPath));
    },
  );
}
