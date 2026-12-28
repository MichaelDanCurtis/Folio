import 'dart:io';

/// Fonts installed on the test machine. Linux uses Liberation for the same
/// proportional, serif and fixed-width roles. These checks exercise wrapping,
/// hit testing and layout invariants, not pixel equivalence between OSes.
abstract final class DesktopFonts {
  static final system = _installed('SFNS.ttf', 'Sans', 'segoeui.ttf');
  static final mono = _installed('Menlo.ttc', 'Mono', 'consola.ttf');
  static final systemMono = _installed('SFNSMono.ttf', 'Mono', 'consola.ttf');
  static final sans = _installed('Supplemental/Arial.ttf', 'Sans', 'arial.ttf');
  static final serif = _installed(
    'Supplemental/Georgia.ttf',
    'Serif',
    'georgia.ttf',
  );
  static final times = _installed(
    'Supplemental/Times New Roman.ttf',
    'Serif',
    'times.ttf',
  );
  static final icons = _materialIcons();

  static String _installed(String apple, String role, String windows) {
    final candidates = [
      if (Platform.isMacOS) '/System/Library/Fonts/$apple',
      if (Platform.isWindows)
        '${Platform.environment['WINDIR'] ?? 'C:/Windows'}/Fonts/$windows',
      for (final folder in ['liberation2', 'liberation'])
        '/usr/share/fonts/truetype/$folder/Liberation$role-Regular.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVu${role == 'Mono' ? 'SansMono' : role}.ttf',
    ];
    return _firstFile(
      candidates,
      'Install the system fonts or fonts-liberation.',
    );
  }

  static String _materialIcons() {
    final sdk = Platform.environment['FLUTTER_ROOT'];
    // flutter_tester usually lives in artifacts/engine/<host>/.
    final artifacts = File(Platform.resolvedExecutable).parent.parent.parent;
    const relative = 'material_fonts/MaterialIcons-Regular.otf';
    return _firstFile([
      if (sdk != null) '$sdk/bin/cache/artifacts/$relative',
      '${artifacts.path}/$relative',
    ], 'Run flutter precache and check FLUTTER_ROOT.');
  }

  static String _firstFile(List<String> paths, String hint) {
    return paths.firstWhere(
      (path) => File(path).existsSync(),
      orElse: () => throw StateError('$hint Tried ${paths.join(', ')}'),
    );
  }
}
