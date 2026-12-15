enum VisualNodeKind { screen, text, button, image, column, row, container }

class VisualNode {
  VisualNode({
    required this.id,
    required this.kind,
    this.text = '',
    this.x = 0,
    this.y = 0,
    this.width = 100,
    this.height = 48,
    List<String>? children,
  }) : children = List.unmodifiable(children ?? const <String>[]);

  final String id;
  final VisualNodeKind kind;
  final String text;
  final double x;
  final double y;
  final double width;
  final double height;
  final List<String> children;

  VisualNode copyWith({double? x, double? y, double? width, double? height,
      String? text, List<String>? children}) => VisualNode(
        id: id, kind: kind, text: text ?? this.text, x: x ?? this.x,
        y: y ?? this.y, width: width ?? this.width, height: height ?? this.height,
        children: children ?? this.children);

  Map<String, Object?> toJson() => {
    'id': id, 'kind': kind.name, 'text': text, 'x': x, 'y': y,
    'width': width, 'height': height, 'children': children,
  };
}

class VisualBuilderDocument {
  VisualBuilderDocument({Iterable<VisualNode>? nodes})
      : _nodes = {for (final node in nodes ?? const <VisualNode>[]) node.id: node};

  final Map<String, VisualNode> _nodes;
  List<VisualNode> get nodes => List.unmodifiable(_nodes.values);

  bool add(VisualNode node) {
    if (_nodes.containsKey(node.id)) return false;
    _nodes[node.id] = node;
    return true;
  }

  bool remove(String id) => _nodes.remove(id) != null;

  bool update(VisualNode node) {
    if (!_nodes.containsKey(node.id)) return false;
    _nodes[node.id] = node;
    return true;
  }

  VisualNode? find(String id) => _nodes[id];

  List<String> validate() {
    final errors = <String>[];
    for (final node in _nodes.values) {
      if (node.width <= 0 || node.height <= 0) errors.add('${node.id}: invalid size');
      for (final child in node.children) {
        if (!_nodes.containsKey(child)) errors.add('${node.id}: missing child $child');
      }
    }
    return List.unmodifiable(errors);
  }

  List<Map<String, Object?>> exportJson() =>
      nodes.map((node) => node.toJson()).toList(growable: false);
}
