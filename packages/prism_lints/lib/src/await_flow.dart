import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'ast_utils.dart';

/// Whether [e] being true proves the object is still mounted.
bool mountedWhenTrue(Expression e) {
  final x = unwrap(e);
  if (_isMountedRead(x)) return true;
  if (x is PrefixExpression && x.operator.type == TokenType.BANG) {
    return mountedWhenFalse(x.operand);
  }
  if (x is BinaryExpression) {
    switch (x.operator.type) {
      case TokenType.AMPERSAND_AMPERSAND:
        return mountedWhenTrue(x.leftOperand) || mountedWhenTrue(x.rightOperand);
      case TokenType.BAR_BAR:
        return mountedWhenTrue(x.leftOperand) && mountedWhenTrue(x.rightOperand);
      case TokenType.EQ_EQ:
        return _isBool(x.rightOperand, true) && mountedWhenTrue(x.leftOperand) ||
            _isBool(x.rightOperand, false) && mountedWhenFalse(x.leftOperand);
      case TokenType.BANG_EQ:
        return _isBool(x.rightOperand, false) &&
                mountedWhenTrue(x.leftOperand) ||
            _isBool(x.rightOperand, true) && mountedWhenFalse(x.leftOperand);
      default:
        return false;
    }
  }
  return false;
}

/// Whether [e] being false proves the object is still mounted.
bool mountedWhenFalse(Expression e) {
  final x = unwrap(e);
  if (x is PrefixExpression && x.operator.type == TokenType.BANG) {
    return mountedWhenTrue(x.operand);
  }
  if (x is BinaryExpression) {
    switch (x.operator.type) {
      case TokenType.BAR_BAR:
        return mountedWhenFalse(x.leftOperand) ||
            mountedWhenFalse(x.rightOperand);
      case TokenType.AMPERSAND_AMPERSAND:
        return mountedWhenFalse(x.leftOperand) &&
            mountedWhenFalse(x.rightOperand);
      case TokenType.EQ_EQ:
        return _isBool(x.rightOperand, false) && mountedWhenTrue(x.leftOperand);
      case TokenType.BANG_EQ:
        return _isBool(x.rightOperand, true) && mountedWhenTrue(x.leftOperand);
      default:
        return false;
    }
  }
  return false;
}

bool _isBool(Expression e, bool value) {
  final x = unwrap(e);
  return x is BooleanLiteral && x.value == value;
}

/// `mounted`, `context.mounted`, `ref.mounted`, `this.mounted`.
bool _isMountedRead(Expression x) => switch (x) {
  SimpleIdentifier() => x.name == 'mounted',
  PrefixedIdentifier() => x.identifier.name == 'mounted',
  PropertyAccess() => x.propertyName.name == 'mounted',
  _ => false,
};

/// Walks one async function body in evaluation order, tracking whether an
/// `await` has happened since the last proof that the owner is still mounted.
///
/// [isSensitive] picks the nodes that must not run in that "dirty" window
/// (`setState(...)`, `state = ...`); each is passed to [report] at most once.
///
/// Nested function expressions are not entered: each async closure is its own
/// body and is analysed separately from a clean start.
class AwaitFlow extends RecursiveAstVisitor<void> {
  AwaitFlow({required this.isSensitive, required this.report});

  final bool Function(AstNode node) isSensitive;
  final void Function(AstNode node) report;
  final Set<AstNode> _reported = {};

  bool _dirty = false;

  void run(FunctionBody body) {
    _dirty = false;
    if (body is BlockFunctionBody) {
      body.block.accept(this);
    } else if (body is ExpressionFunctionBody) {
      body.expression.accept(this);
    }
  }

  void _check(AstNode node) {
    if (_dirty && isSensitive(node) && _reported.add(node)) report(node);
  }

  void _loop(void Function() visitBody) {
    final start = _dirty;
    visitBody();
    if (_dirty && !start) {
      // A later iteration starts after the awaits of an earlier one.
      visitBody();
    }
    _dirty = _dirty || start;
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {}

  @override
  void visitAwaitExpression(AwaitExpression node) {
    super.visitAwaitExpression(node);
    _dirty = true;
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    super.visitMethodInvocation(node);
    _check(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    super.visitAssignmentExpression(node);
    _check(node);
  }

  @override
  void visitIfStatement(IfStatement node) {
    node.expression.accept(this);
    node.caseClause?.accept(this);
    final afterCondition = _dirty;

    _dirty = afterCondition && !mountedWhenTrue(node.expression);
    node.thenStatement.accept(this);
    final thenEnd = exits(node.thenStatement) ? false : _dirty;

    _dirty = afterCondition && !mountedWhenFalse(node.expression);
    node.elseStatement?.accept(this);
    final elseEnd = exits(node.elseStatement) ? false : _dirty;

    _dirty = thenEnd || elseEnd;
  }

  @override
  void visitIfElement(IfElement node) {
    node.expression.accept(this);
    node.caseClause?.accept(this);
    final afterCondition = _dirty;

    _dirty = afterCondition && !mountedWhenTrue(node.expression);
    node.thenElement.accept(this);
    final thenEnd = _dirty;

    _dirty = afterCondition && !mountedWhenFalse(node.expression);
    node.elseElement?.accept(this);
    _dirty = thenEnd || _dirty;
  }

  @override
  void visitConditionalExpression(ConditionalExpression node) {
    node.condition.accept(this);
    final afterCondition = _dirty;

    _dirty = afterCondition && !mountedWhenTrue(node.condition);
    node.thenExpression.accept(this);
    final thenEnd = _dirty;

    _dirty = afterCondition && !mountedWhenFalse(node.condition);
    node.elseExpression.accept(this);
    _dirty = thenEnd || _dirty;
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    final type = node.operator.type;
    if (type != TokenType.AMPERSAND_AMPERSAND && type != TokenType.BAR_BAR) {
      super.visitBinaryExpression(node);
      return;
    }
    node.leftOperand.accept(this);
    final afterLeft = _dirty;
    final proven = type == TokenType.AMPERSAND_AMPERSAND
        ? mountedWhenTrue(node.leftOperand)
        : mountedWhenFalse(node.leftOperand);
    if (proven) _dirty = false;
    node.rightOperand.accept(this);
    _dirty = afterLeft || _dirty;
  }

  @override
  void visitForStatement(ForStatement node) {
    node.forLoopParts.accept(this);
    if (node.awaitKeyword != null) _dirty = true;
    _loop(() => node.body.accept(this));
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    _loop(() {
      node.condition.accept(this);
      node.body.accept(this);
    });
  }

  @override
  void visitDoStatement(DoStatement node) {
    _loop(() {
      node.body.accept(this);
      node.condition.accept(this);
    });
  }

  @override
  void visitTryStatement(TryStatement node) {
    final start = _dirty;
    node.body.accept(this);
    var anyEnd = exits(node.body) ? false : _dirty;
    var interrupted = start || containsAwait(node.body);

    for (final clause in node.catchClauses) {
      // The exception may have been thrown right after any await in the body.
      _dirty = interrupted;
      clause.body.accept(this);
      if (!exits(clause.body)) anyEnd = anyEnd || _dirty;
    }
    for (final clause in node.catchClauses) {
      interrupted = interrupted || containsAwait(clause.body);
    }

    final finallyBlock = node.finallyBlock;
    if (finallyBlock == null) {
      _dirty = anyEnd;
      return;
    }
    _dirty = interrupted;
    finallyBlock.accept(this);
    final finallyProvesMounted = interrupted && !_dirty;
    _dirty = finallyProvesMounted
        ? false
        : anyEnd || containsAwait(finallyBlock);
  }

  @override
  void visitSwitchStatement(SwitchStatement node) {
    node.expression.accept(this);
    final start = _dirty;
    var anyEnd = false;
    var hasDefault = false;
    for (final member in node.members) {
      if (member is SwitchDefault) hasDefault = true;
      _dirty = start;
      member.accept(this);
      final last = member.statements.lastOrNull;
      final leavesFunction =
          last is ReturnStatement ||
          (last is ExpressionStatement &&
              unwrap(last.expression) is ThrowExpression);
      if (!leavesFunction) anyEnd = anyEnd || _dirty;
    }
    _dirty = anyEnd || (start && !hasDefault);
  }

  @override
  void visitSwitchExpression(SwitchExpression node) {
    node.expression.accept(this);
    final start = _dirty;
    var anyEnd = false;
    for (final switchCase in node.cases) {
      _dirty = start;
      switchCase.accept(this);
      anyEnd = anyEnd || _dirty;
    }
    _dirty = anyEnd;
  }
}
