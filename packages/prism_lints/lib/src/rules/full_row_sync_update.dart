import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../ast_utils.dart';
import '../severities.dart';

/// `syncRecordUpdate(table, id, fields)` where `fields` is a whole row.
///
/// The CRDT stamps a clock per column, so re-emitting every column clobbers
/// concurrent edits on columns this writer never touched, and re-emitting
/// `is_deleted: false` resurrects a row a peer deleted. Updates must carry
/// only the changed columns (`diffSyncFields`).
///
/// Fix commits: 1bdef5a0, 94f5d950, 3573d338.
class FullRowSyncUpdate extends MultiAnalysisRule {
  static const LintCode fullRow = LintCode(
    'full_row_sync_update',
    "syncRecordUpdate is given the whole row from '{0}'.",
    correctionMessage:
        'Emit only the changed columns: diffSyncFields(before, after), or a '
        'literal patch.',
    severity: Severities.fullRowSyncUpdate,
  );

  static const LintCode isDeleted = LintCode(
    'full_row_sync_update',
    "syncRecordUpdate patch carries 'is_deleted', which can resurrect a row "
        'a peer deleted.',
    correctionMessage:
        "Drop 'is_deleted' from update patches; only a literal "
        "'is_deleted': true soft delete may carry it.",
    uniqueName: 'LintCode.full_row_sync_update_is_deleted',
    severity: Severities.fullRowSyncUpdate,
  );

  FullRowSyncUpdate()
    : super(
        name: 'full_row_sync_update',
        description:
            'syncRecordUpdate must be given a narrow patch, not a full row.',
      );

  @override
  List<DiagnosticCode> get diagnosticCodes => [fullRow, isDeleted];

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

final _fieldsHelper = RegExp(r'^_\w*Fields$');

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final MultiAnalysisRule rule;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name != 'syncRecordUpdate') return;
    final positional = positionalArgs(node.argumentList);
    if (positional.length < 3) return;
    final argument = positional[2];
    final value = _resolveLocal(unwrap(argument), node);

    if (value is MethodInvocation &&
        value.target == null &&
        _fieldsHelper.hasMatch(value.methodName.name)) {
      rule.reportAtNode(
        argument,
        diagnosticCode: FullRowSyncUpdate.fullRow,
        arguments: [value.methodName.name],
      );
      return;
    }

    if (value is SetOrMapLiteral) {
      for (final element in value.elements) {
        if (element is! MapLiteralEntry) continue;
        final key = unwrap(element.key);
        if (key is! SimpleStringLiteral || key.value != 'is_deleted') continue;
        final entryValue = unwrap(element.value);
        if (entryValue is BooleanLiteral && entryValue.value) continue;
        rule.reportAtNode(
          identical(value, unwrap(argument)) ? element : argument,
          diagnosticCode: FullRowSyncUpdate.isDeleted,
        );
      }
    }
  }

  /// If [e] names a local variable, its initializer; otherwise [e].
  Expression _resolveLocal(Expression e, AstNode from) {
    if (e is! SimpleIdentifier) return e;
    final element = e.element;
    if (element is! LocalVariableElement) return e;
    final body = from.thisOrAncestorOfType<FunctionBody>();
    if (body == null) return e;
    final finder = _InitializerFinder(element);
    body.accept(finder);
    final initializer = finder.initializer;
    return initializer == null ? e : unwrap(initializer);
  }
}

class _InitializerFinder extends RecursiveAstVisitor<void> {
  _InitializerFinder(this.target);

  final LocalVariableElement target;
  Expression? initializer;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.declaredFragment?.element == target) {
      initializer = node.initializer;
      return;
    }
    super.visitVariableDeclaration(node);
  }
}
