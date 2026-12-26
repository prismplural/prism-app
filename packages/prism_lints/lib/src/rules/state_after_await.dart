import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../ast_utils.dart';
import '../await_flow.dart';
import '../severities.dart';

/// `setState(...)` in a `State` class after an `await`, with no `mounted`
/// check in between.
///
/// Fix commits: 1457838f, 2da52af4.
class SetStateAfterAwait extends AnalysisRule {
  static const LintCode code = LintCode(
    'set_state_after_await',
    'setState() runs after an await without a mounted check.',
    correctionMessage:
        "Add 'if (!mounted) return;' after the await, or guard the call with "
        "'if (mounted)'.",
    severity: Severities.setStateAfterAwait,
  );

  SetStateAfterAwait()
    : super(
        name: 'set_state_after_await',
        description:
            'A State must check mounted between an await and setState().',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    // App code only: tests exercise these shapes on purpose.
    if (!context.isInLibDir) return;
    final visitor = _ClassVisitor(
      appliesTo: isStateClass,
      isSensitive: _isSetState,
      report: (node) =>
          reportAtNode((node as MethodInvocation).methodName),
    );
    registry.addClassDeclaration(this, visitor);
    registry.addMixinDeclaration(this, visitor);
  }

  static bool _isSetState(AstNode node) =>
      node is MethodInvocation &&
      node.methodName.name == 'setState' &&
      (node.target == null || node.target is ThisExpression) &&
      // Not a StatefulBuilder's `setState` parameter.
      node.methodName.element is MethodElement;
}

/// `state = ...` in a Riverpod notifier after an `await` (including
/// `state = await ...`), with no `ref.mounted` check in between.
///
/// Fix commit: 5f2cb8ef.
class NotifierStateAfterAwait extends AnalysisRule {
  static const LintCode code = LintCode(
    'notifier_state_after_await',
    'Notifier state is assigned after an await without a ref.mounted check.',
    correctionMessage:
        "Await into a local, then assign under 'if (ref.mounted)' (or return "
        "early with 'if (!ref.mounted) return;').",
    severity: Severities.notifierStateAfterAwait,
  );

  NotifierStateAfterAwait()
    : super(
        name: 'notifier_state_after_await',
        description:
            'A Notifier must check ref.mounted between an await and a state '
            'assignment.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    // App code only: tests exercise these shapes on purpose.
    if (!context.isInLibDir) return;
    final visitor = _ClassVisitor(
      appliesTo: isNotifierClass,
      isSensitive: _isStateAssignment,
      report: (node) =>
          reportAtNode((node as AssignmentExpression).leftHandSide),
    );
    registry.addClassDeclaration(this, visitor);
    registry.addMixinDeclaration(this, visitor);
  }

  static bool _isStateAssignment(AstNode node) {
    if (node is! AssignmentExpression) return false;
    final lhs = node.leftHandSide;
    final named = switch (lhs) {
      SimpleIdentifier() => lhs.name == 'state',
      PropertyAccess() =>
        lhs.target is ThisExpression && lhs.propertyName.name == 'state',
      _ => false,
    };
    return named && node.writeElement is SetterElement;
  }
}

class _ClassVisitor extends SimpleAstVisitor<void> {
  _ClassVisitor({
    required this.appliesTo,
    required this.isSensitive,
    required this.report,
  });

  final bool Function(InterfaceElement? element) appliesTo;
  final bool Function(AstNode node) isSensitive;
  final void Function(AstNode node) report;

  @override
  void visitClassDeclaration(ClassDeclaration node) => _visit(node);

  @override
  void visitMixinDeclaration(MixinDeclaration node) => _visit(node);

  void _visit(AstNode node) {
    if (!appliesTo(declaredInterface(node))) return;
    final collector = AsyncBodyCollector();
    node.accept(collector);
    final flow = AwaitFlow(isSensitive: isSensitive, report: report);
    for (final body in collector.bodies) {
      flow.run(body);
    }
  }
}
