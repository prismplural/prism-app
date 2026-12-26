import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import '../ast_utils.dart';
import '../severities.dart';

/// An async tap handler in a `State` that raises a busy flag but can still be
/// entered twice: two taps in one frame both land before the rebuild that
/// disables the button, so the handler itself must return when the flag is
/// already set, and must set it before its first `await`.
///
/// Fix commits: ac4a2ec2, 6c70ff88, 77426cfb.
class AsyncTapWithoutReentryGuard extends MultiAnalysisRule {
  static const LintCode noGuard = LintCode(
    'async_tap_without_reentry_guard',
    "Tap handler '{0}' sets '{1}' but does not first return when it is "
        'already set, so a second tap runs it again.',
    correctionMessage: "Start the handler with 'if ({1}) return;'.",
    severity: Severities.asyncTapWithoutReentryGuard,
  );

  static const LintCode setAfterAwait = LintCode(
    'async_tap_without_reentry_guard',
    "Tap handler '{0}' sets '{1}' only after its first await, so a second "
        'tap gets in before the flag is raised.',
    correctionMessage: "Set '{1}' before the first await.",
    uniqueName: 'LintCode.async_tap_without_reentry_guard_after_await',
    severity: Severities.asyncTapWithoutReentryGuard,
  );

  AsyncTapWithoutReentryGuard()
    : super(
        name: 'async_tap_without_reentry_guard',
        description:
            'Async tap handlers with a busy flag must guard against re-entry.',
      );

  @override
  List<DiagnosticCode> get diagnosticCodes => [noGuard, setAfterAwait];

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    // App code only: tests exercise these shapes on purpose.
    if (!context.isInLibDir) return;
    registry.addClassDeclaration(this, _Visitor(this));
  }
}

const _tapArguments = {'onPressed', 'onTap'};

/// `_saving`, `_isLoading`, `_isRepairingFronting`, `_busy`, `_captureInFlight`.
final _busyName = RegExp(r'ing($|[A-Z_])|[Bb]usy|InFlight|InProgress');

class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final MultiAnalysisRule rule;

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    if (!isStateClass(node.declaredFragment?.element)) return;

    final boolFields = <String>{};
    final methods = <String, MethodDeclaration>{};
    for (final member in node.body.members) {
      if (member is FieldDeclaration && !member.isStatic) {
        final type = member.fields.type;
        final declaredBool = type is NamedType && type.name.lexeme == 'bool';
        for (final variable in member.fields.variables) {
          if (declaredBool || variable.initializer is BooleanLiteral) {
            boolFields.add(variable.name.lexeme);
          }
        }
      } else if (member is MethodDeclaration && !member.isStatic) {
        methods[member.name.lexeme] = member;
      }
    }
    if (boolFields.isEmpty || methods.isEmpty) return;

    final taps = _TapReferenceCollector(methods.keys.toSet());
    node.accept(taps);

    for (final name in taps.referenced) {
      final method = methods[name]!;
      if (method.isGetter || method.isSetter) continue;
      if (!method.body.isAsynchronous || method.body.isGenerator) continue;
      _checkHandler(method, boolFields, methods);
    }
  }

  void _checkHandler(
    MethodDeclaration method,
    Set<String> boolFields,
    Map<String, MethodDeclaration> methods,
  ) {
    final scan = _HandlerScan(boolFields);
    method.body.accept(scan);
    final firstSet = scan.firstSet;
    if (firstSet == null) return;
    final field = scan.firstSetField!;
    // A busy flag is lowered again by the handler, or is named like one.
    // Other bools set to true (`_acknowledged`, `_opened`) record a result.
    if (!scan.lowered.contains(field) && !_busyName.hasMatch(field)) return;
    final firstAwait = scan.firstAwaitOffset;

    final guarded = scan.ifStatements.any((statement) {
      if (statement.offset >= firstSet.offset) return false;
      if (firstAwait != null && statement.offset > firstAwait) return false;
      final condition = statement.expression;
      // if (_busy) return;
      if (exits(statement.thenStatement) &&
          _trueWhenSet(condition, field, methods)) {
        return true;
      }
      // if (!_busy) { _busy = true; ... }
      return firstSet.offset < statement.thenStatement.end &&
          firstSet.offset > statement.thenStatement.offset &&
          _falseWhenSet(condition, field, methods);
    });

    if (!guarded) {
      rule.reportAtToken(
        method.name,
        diagnosticCode: AsyncTapWithoutReentryGuard.noGuard,
        arguments: [method.name.lexeme, field],
      );
    } else if (firstAwait != null && firstAwait < firstSet.offset) {
      rule.reportAtToken(
        method.name,
        diagnosticCode: AsyncTapWithoutReentryGuard.setAfterAwait,
        arguments: [method.name.lexeme, field],
      );
    }
  }

  /// Whether [field] being true makes [condition] true.
  bool _trueWhenSet(
    Expression condition,
    String field,
    Map<String, MethodDeclaration> methods,
  ) {
    final x = unwrap(condition);
    if (_isField(x, field)) return true;
    if (x is BinaryExpression) {
      final left = x.leftOperand;
      final right = x.rightOperand;
      if (x.operator.type == TokenType.BAR_BAR) {
        return _trueWhenSet(left, field, methods) ||
            _trueWhenSet(right, field, methods);
      }
      if (x.operator.type == TokenType.AMPERSAND_AMPERSAND) {
        return _trueWhenSet(left, field, methods) &&
            _trueWhenSet(right, field, methods);
      }
      return false;
    }
    if (x is PrefixExpression && x.operator.type == TokenType.BANG) {
      return _falseWhenSet(x.operand, field, methods);
    }
    return _memberMentions(x, field, methods);
  }

  /// Whether [field] being true makes [condition] false.
  bool _falseWhenSet(
    Expression condition,
    String field,
    Map<String, MethodDeclaration> methods,
  ) {
    final x = unwrap(condition);
    if (x is PrefixExpression && x.operator.type == TokenType.BANG) {
      return _trueWhenSet(x.operand, field, methods);
    }
    if (x is BinaryExpression) {
      final left = x.leftOperand;
      final right = x.rightOperand;
      if (x.operator.type == TokenType.AMPERSAND_AMPERSAND) {
        return _falseWhenSet(left, field, methods) ||
            _falseWhenSet(right, field, methods);
      }
      if (x.operator.type == TokenType.BAR_BAR) {
        return _falseWhenSet(left, field, methods) &&
            _falseWhenSet(right, field, methods);
      }
      return false;
    }
    return _memberMentions(x, field, methods);
  }

  bool _isField(Expression x, String field) => switch (x) {
    SimpleIdentifier() => x.name == field,
    PropertyAccess() =>
      x.target is ThisExpression && x.propertyName.name == field,
    _ => false,
  };

  /// A getter or method of the same class whose body reads [field], such as
  /// `bool get _canSave => !_saving && _valid`. Its polarity is not checked.
  bool _memberMentions(
    Expression x,
    String field,
    Map<String, MethodDeclaration> methods,
  ) {
    final name = switch (x) {
      SimpleIdentifier() => x.name,
      MethodInvocation() when x.target == null => x.methodName.name,
      _ => null,
    };
    final member = methods[name];
    if (member == null) return false;
    final finder = _IdentifierFinder(field);
    member.body.accept(finder);
    return finder.found;
  }
}

/// Methods of the class named inside an `onPressed:` / `onTap:` argument.
class _TapReferenceCollector extends RecursiveAstVisitor<void> {
  _TapReferenceCollector(this.methodNames);

  final Set<String> methodNames;
  final Set<String> referenced = {};
  int _depth = 0;

  @override
  void visitNamedArgument(NamedArgument node) {
    final isTap = _tapArguments.contains(node.name.lexeme);
    if (isTap) _depth++;
    super.visitNamedArgument(node);
    if (isTap) _depth--;
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_depth > 0 &&
        methodNames.contains(node.name) &&
        node.element is MethodElement) {
      referenced.add(node.name);
    }
  }
}

class _HandlerScan extends RecursiveAstVisitor<void> {
  _HandlerScan(this.boolFields);

  final Set<String> boolFields;
  /// Fields set back to false somewhere in the handler.
  final Set<String> lowered = {};
  AssignmentExpression? firstSet;
  String? firstSetField;
  int? firstAwaitOffset;
  final List<IfStatement> ifStatements = [];

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // Only setState's callback runs as part of the handler itself.
    final list = node.parent;
    final call = list?.parent;
    if (list is ArgumentList &&
        call is MethodInvocation &&
        call.methodName.name == 'setState') {
      super.visitFunctionExpression(node);
    }
  }

  @override
  void visitAwaitExpression(AwaitExpression node) {
    super.visitAwaitExpression(node);
    firstAwaitOffset ??= node.offset;
  }

  @override
  void visitIfStatement(IfStatement node) {
    ifStatements.add(node);
    super.visitIfStatement(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    if (node.operator.type != TokenType.EQ) return;
    final rhs = unwrap(node.rightHandSide);
    if (rhs is! BooleanLiteral) return;
    final lhs = node.leftHandSide;
    final name = switch (lhs) {
      SimpleIdentifier() => lhs.name,
      PropertyAccess() when lhs.target is ThisExpression =>
        lhs.propertyName.name,
      _ => null,
    };
    if (name == null || !boolFields.contains(name)) return;
    if (!rhs.value) {
      lowered.add(name);
      return;
    }
    if (firstSet != null) return;
    firstSet = node;
    firstSetField = name;
  }
}

class _IdentifierFinder extends RecursiveAstVisitor<void> {
  _IdentifierFinder(this.name);

  final String name;
  bool found = false;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == name) found = true;
  }
}
