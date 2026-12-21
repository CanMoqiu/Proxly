import '../../services/router_tool.dart';

/// Only runtime logs with a matching Clear Log button in the LuCI panel.
abstract final class RuntimeLog {
  static List<String> files(RouterTool tool) => switch (tool) {
        RouterTool.openClash => const ['/tmp/openclash.log'],
        RouterTool.nikki => const [
            '/var/log/nikki/app.log',
            '/var/log/nikki/core.log'
          ],
        RouterTool.passWall => const ['/tmp/log/passwall.log'],
        RouterTool.singBox || RouterTool.generic => const [],
      };

  static String cleanup(RouterTool tool) {
    final logs = files(tool);
    if (logs.isEmpty) return '';
    // Check all paths before changing any file. Missing logs stay absent.
    return '''
for log in ${logs.join(' ')}; do
'''
        r'''
  [ ! -L "$log" ] || exit 1
  [ -e "$log" ] || continue
  [ -f "$log" ] && [ -w "$log" ] || exit 1
  [ "$(ls -ldn "$log" | awk '{print $2}')" = 1 ] || exit 1
done
'''
        '''
for log in ${logs.join(' ')}; do
'''
        r'''
  [ -e "$log" ] || continue
  [ ! -L "$log" ] && [ -f "$log" ] && : > "$log" || exit 1
done
''';
  }
}
