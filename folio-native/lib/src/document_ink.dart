/// Named Word highlighter colors. A custom RGB background uses run shading.
const documentInks = [
  ('#FFFF00', 'Yellow'),
  ('#00FF00', 'Bright green'),
  ('#00FFFF', 'Turquoise'),
  ('#FF00FF', 'Pink'),
  ('#0000FF', 'Blue'),
  ('#FF0000', 'Red'),
  ('#000080', 'Dark blue'),
  ('#008080', 'Teal'),
  ('#008000', 'Green'),
  ('#800080', 'Violet'),
  ('#800000', 'Dark red'),
  ('#808000', 'Dark yellow'),
  ('#808080', 'Dark gray'),
  ('#C0C0C0', 'Light gray'),
  ('#000000', 'Black'),
  ('#FFFFFF', 'White'),
];

final _colors = documentInks.map((color) => color.$1).toSet();

/// Previous versions and RTF readers use one background for both layers.
/// Preserve its visible color when Word cannot represent it as highlighter ink.
void normalizeTextBackground(Map<String, dynamic> attrs) {
  final value = attrs['background'];
  if (value is String && !_colors.contains(value.toUpperCase())) {
    attrs.remove('background');
    attrs['wordShading'] = value;
  }
}
