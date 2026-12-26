import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../ast_utils.dart';
import '../severities.dart';

/// Inside the arguments of a dialog/sheet opener, popping with the context that
/// was passed as `context:` targets the caller's navigator. These openers push
/// on the root navigator, so under a nested (tab) navigator the pop closes the
/// screen instead of the dialog.
///
/// Fix commits: 88991ad1, d6811c57, c1779a90.
class DialogPopWithCallerContext extends AnalysisRule {
  static const LintCode code = LintCode(
    'dialog_pop_with_caller_context',
    "This pops with '{0}', the context the dialog was opened from, so it can "
        'close the screen under the dialog instead of the dialog.',
    correctionMessage:
        "Use the builder's own context (wrap the action in a Builder), or "
        "'Navigator.of({0}, rootNavigator: true)'.",
    severity: Severities.dialogPopWithCallerContext,
  );

  DialogPopWithCallerContext()
    : super(
        name: 'dialog_pop_with_caller_context',
        description:
            'Dialog actions must not pop with the context the dialog was '
            'opened from.',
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
    registry.addMethodInvocation(this, _Visitor(this));
  }
}

const _openerFunctions = {
  'showDialog',
  'showGeneralDialog',
  'showDetailSideSheet',
};
const _openerClasses = {'PrismDialog', 'PrismSheet'};
const _popMethods = {'pop', 'maybePop'};

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (!_isOpener(node)) return;
    final args = node.argumentList;

    // An opener told to use the nearest navigator is popped correctly by the
    // caller's context.
    final useRoot = namedArg(args, 'useRootNavigator');
    if (useRoot != null && unwrap(useRoot) is! BooleanLiteral) return;
    if (useRoot != null && !(unwrap(useRoot) as BooleanLiteral).value) return;

    final contextArg =
        namedArg(args, 'context') ?? positionalArgs(args).firstOrNull;
    if (contextArg == null) return;
    final contextExpr = unwrap(contextArg);
    if (contextExpr is! SimpleIdentifier) return;
    final contextElement = contextExpr.element;
    if (contextElement == null) return;

    args.accept(_PopFinder(rule, contextElement));
  }

  bool _isOpener(MethodInvocation node) {
    final name = node.methodName.name;
    final target = node.target;
    if (target == null) return _openerFunctions.contains(name);
    return name == 'show' &&
        target is SimpleIdentifier &&
        _openerClasses.contains(target.name);
  }
}

class _PopFinder extends RecursiveAstVisitor<void> {
  _PopFinder(this.rule, this.callerContext);

  final AnalysisRule rule;
  final Element callerContext;

  bool _isCallerContext(Expression? e) {
    if (e == null) return false;
    final x = unwrap(e);
    return x is SimpleIdentifier && x.element == callerContext;
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    final target = node.target;
    final args = node.argumentList;

    if (target is SimpleIdentifier && target.name == 'Navigator') {
      final first = positionalArgs(args).firstOrNull;
      if (_isCallerContext(first)) {
        if (name == 'of' || name == 'maybeOf') {
          // Navigator.of(context) without rootNavigator: true.
          final root = namedArg(args, 'rootNavigator');
          final rootIsFalse =
              root == null ||
              (unwrap(root) is BooleanLiteral &&
                  !(unwrap(root) as BooleanLiteral).value);
          if (rootIsFalse) _report(node, first!);
        } else if (_popMethods.contains(name)) {
          // Navigator.pop(context).
          _report(node, first!);
        }
      }
    } else if (_popMethods.contains(name) && _isCallerContext(target)) {
      // context.pop() (go_router).
      _report(node, target!);
    }
    super.visitMethodInvocation(node);
  }

  void _report(MethodInvocation node, Expression contextExpr) {
    rule.reportAtNode(node, arguments: [contextExpr.toSource()]);
  }
}
