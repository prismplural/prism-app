import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../ast_utils.dart';
import '../severities.dart';

/// A sync emission, outbox drain or FFI call lexically inside a closure passed
/// to a raw `transaction(...)`. A rollback then leaves a phantom op, and an
/// awaited drain waits on the transaction it is running in. Data writes and
/// their emissions belong in `runSyncedWrite`, with dispatch after commit.
///
/// Fix commits: 57c72007, 0e740d59.
class SyncEmissionInTransaction extends AnalysisRule {
  static const LintCode code = LintCode(
    'sync_emission_in_transaction',
    "'{0}' is called inside a raw transaction() closure.",
    correctionMessage:
        'Use runSyncedWrite for the write and its emission, and run drains '
        'and FFI calls after the transaction commits.',
    severity: Severities.syncEmissionInTransaction,
  );

  SyncEmissionInTransaction()
    : super(
        name: 'sync_emission_in_transaction',
        description:
            'Sync emissions, outbox drains and FFI calls must not run inside '
            'a raw database transaction.',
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
    registry.addMethodInvocation(this, _EmissionVisitor(this));
  }
}

const _emissions = {
  'syncRecordCreate',
  'syncRecordUpdate',
  'syncRecordDelete',
  'triggerOutboxDrain',
};

class _EmissionVisitor extends SimpleAstVisitor<void> {
  _EmissionVisitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final String label;
    if (_emissions.contains(node.methodName.name)) {
      label = node.methodName.name;
    } else if (_isFfiCall(node)) {
      label = 'ffi.${node.methodName.name}';
    } else {
      return;
    }
    if (!_insideTransactionClosure(node)) return;
    rule.reportAtNode(node.methodName, arguments: [label]);
  }

  /// A call through the `ffi` import prefix: `ffi.foo()`, `ffi.Bar.baz()`.
  bool _isFfiCall(MethodInvocation node) {
    Expression? target = node.target;
    while (true) {
      switch (target) {
        case SimpleIdentifier():
          return target.name == 'ffi' && target.element is PrefixElement;
        case PrefixedIdentifier():
          target = target.prefix;
        case PropertyAccess():
          target = target.target;
        default:
          return false;
      }
    }
  }

  bool _insideTransactionClosure(AstNode node) {
    AstNode? current = node.parent;
    while (current != null) {
      if (current is FunctionExpression) {
        final argument = current.parent;
        final list = argument is NamedArgument ? argument.parent : argument;
        final call = list?.parent;
        if (list is ArgumentList &&
            call is MethodInvocation &&
            call.methodName.name == 'transaction') {
          return true;
        }
      }
      current = current.parent;
    }
    return false;
  }
}

/// `MutationRunner.forDatabase(...)` without `onCommitted:`. Sync ops emitted
/// inside the runner's transaction defer their outbox drain; without the
/// post-commit hook nothing re-fires it.
///
/// Fix commit: a44949fa.
class MutationRunnerWithoutOnCommitted extends AnalysisRule {
  static const LintCode code = LintCode(
    'mutation_runner_without_on_committed',
    'MutationRunner.forDatabase() has no onCommitted: callback, so sync ops '
        'emitted in its transaction are not drained after commit.',
    correctionMessage:
        'Pass onCommitted: () => '
        'triggerInstalledOutboxDrain(syncCurrentHandle.value).',
    severity: Severities.mutationRunnerWithoutOnCommitted,
  );

  MutationRunnerWithoutOnCommitted()
    : super(
        name: 'mutation_runner_without_on_committed',
        description:
            'MutationRunner.forDatabase needs an onCommitted callback that '
            'drains the sync outbox.',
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
    final visitor = _RunnerVisitor(this);
    registry.addInstanceCreationExpression(this, visitor);
    registry.addMethodInvocation(this, visitor);
  }
}

class _RunnerVisitor extends SimpleAstVisitor<void> {
  _RunnerVisitor(this.rule);

  final AnalysisRule rule;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final name = node.constructorName;
    if (name.type.name.lexeme != 'MutationRunner' ||
        name.name?.name != 'forDatabase') {
      return;
    }
    if (namedArg(node.argumentList, 'onCommitted') != null) return;
    rule.reportAtNode(name);
  }

  // Unresolved code parses the factory call as a method invocation.
  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    if (node.methodName.name != 'forDatabase' ||
        target is! SimpleIdentifier ||
        target.name != 'MutationRunner') {
      return;
    }
    if (namedArg(node.argumentList, 'onCommitted') != null) return;
    rule.reportAtNode(node.methodName);
  }
}
