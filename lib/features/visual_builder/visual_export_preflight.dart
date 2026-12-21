import 'package:bisho_ide/core/services/visual_builder_ast.dart';

class VisualExportPreflightReport {
  const VisualExportPreflightReport(this.issues);
  final List<String> issues;
  bool get isReady => issues.isEmpty;
}

class VisualExportPreflight {
  const VisualExportPreflight();

  static final RegExp _identifier = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
  static const Set<String> _reserved = {
    'abstract','as','assert','async','await','break','case','catch','class',
    'const','continue','covariant','default','deferred','do','dynamic','else',
    'enum','export','extends','extension','external','factory','false','final',
    'finally','for','Function','get','hide','if','implements','import','in',
    'interface','is','late','library','mixin','native','new','null','of','on',
    'operator','part','required','rethrow','return','set','show','static',
    'super','switch','sync','this','throw','true','try','typedef','var','void',
    'while','with','yield',
  };

  VisualExportPreflightReport validate(
    VisualBuilderAst project, {
    Set<String> variableNames = const {},
  }) {
    final issues = <String>[...project.validate()];
    final screenIds = project.screens.map((screen) => screen.id).toSet();
    final nodeIds = <String>{};
    final componentIds = project.components.map((component) => component.id).toSet();
    final variables = <String>{};
    for (final name in variableNames) {
      if (!isValidDartIdentifier(name)) {
        issues.add('اسم المتغير "$name" غير صالح في Dart.');
      } else if (!variables.add(name)) {
        issues.add('اسم المتغير "$name" مكرر.');
      }
    }

    void visitBlock(VisualAstBlock block, String path) {
      final inputs = block.inputs;
      if (block.type == VisualAstBlockType.navigate) {
        final target = inputs['screenId']?.toString();
        if (target == null || !screenIds.contains(target)) {
          issues.add('$path: وجهة التنقل غير موجودة "$target".');
        }
      }
      if (block.type == VisualAstBlockType.setText ||
          block.type == VisualAstBlockType.setColor) {
        final target = inputs['targetNodeId']?.toString();
        if (target == null || !nodeIds.contains(target)) {
          issues.add('$path: العنصر المستهدف غير موجود "$target".');
        }
      }
      if (block.type == VisualAstBlockType.getVariable ||
          (block.type == VisualAstBlockType.setVariable && inputs['state'] == true)) {
        final name = inputs['name']?.toString() ?? block.value?.toString() ?? '';
        if (!variables.contains(name)) {
          issues.add('$path: المتغير "$name" غير معرّف.');
        }
      }
      for (var i = 0; i < block.children.length; i++) {
        visitBlock(block.children[i], '$path.children[$i]');
      }
      for (var i = 0; i < block.elseIfBranches.length; i++) {
        final branch = block.elseIfBranches[i];
        for (var j = 0; j < branch.children.length; j++) {
          visitBlock(branch.children[j], '$path.elseIf[$i].children[$j]');
        }
      }
      for (final group in [
        block.elseChildren,
        block.successChildren,
        block.errorChildren,
        block.catchChildren,
      ]) {
        for (var i = 0; i < group.length; i++) {
          visitBlock(group[i], '$path.branch[$i]');
        }
      }
      if (block.next != null) visitBlock(block.next!, '$path.next');
    }

    void visitNode(VisualAstNode node, String path) {
      for (final key in ['textVariable', 'visibilityVariable']) {
        final name = node.properties[key]?.toString();
        if (name != null && name.isNotEmpty && !variables.contains(name)) {
          issues.add('$path: مرجع متغير غير موجود "$name".');
        }
      }
      if (node.type == VisualAstNodeType.custom) {
        final componentId = node.properties['componentId']?.toString();
        if (componentId != null && !componentIds.contains(componentId)) {
          issues.add('$path: المكون المخصص "$componentId" غير موجود.');
        }
      }
      for (var i = 0; i < node.children.length; i++) {
        visitNode(node.children[i], '$path.children[$i]');
      }
      for (final event in node.events) {
        for (var i = 0; i < event.blocks.length; i++) {
          visitBlock(event.blocks[i], '$path.${event.name}[$i]');
        }
      }
    }

    void collectNodeIds(VisualAstNode node) {
      nodeIds.add(node.id);
      for (final child in node.children) {
        collectNodeIds(child);
      }
    }

    for (final screen in project.screens) {
      for (final node in screen.nodes) {
        collectNodeIds(node);
      }
    }
    for (var i = 0; i < project.screens.length; i++) {
      final screen = project.screens[i];
      for (var j = 0; j < screen.nodes.length; j++) {
        visitNode(screen.nodes[j], 'screens[$i].nodes[$j]');
      }
    }
    for (var i = 0; i < project.components.length; i++) {
      visitNode(project.components[i].root, 'components[$i].root');
    }
    return VisualExportPreflightReport(List.unmodifiable(issues.toSet()));
  }

  static bool isValidDartIdentifier(String value) =>
      _identifier.hasMatch(value) && !_reserved.contains(value);
}
