import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

/// Strips parentheses.
Expression unwrap(Expression e) {
  var current = e;
  while (current is ParenthesizedExpression) {
    current = current.expression;
  }
  return current;
}

/// The positional arguments of [list], in order.
List<Expression> positionalArgs(ArgumentList list) => [
  for (final a in list.arguments)
    if (a is! NamedArgument) a.argumentExpression,
];

/// The named argument called [name] in [list], if any.
Expression? namedArg(ArgumentList list, String name) {
  for (final a in list.arguments) {
    if (a is NamedArgument && a.name.lexeme == name) {
      return a.argumentExpression;
    }
  }
  return null;
}

/// Whether the class-like [element] has a supertype accepted by [test].
bool hasSupertype(InterfaceElement? element, bool Function(String name) test) {
  if (element == null) return false;
  for (final type in element.allSupertypes) {
    final name = type.element.name;
    if (name != null && test(name)) return true;
  }
  return false;
}

bool isStateClass(InterfaceElement? element) =>
    hasSupertype(element, (n) => n == 'State');

const _nonRiverpodNotifiers = {'ChangeNotifier', 'ValueNotifier'};

/// Riverpod `Notifier` / `AsyncNotifier` / `StreamNotifier` and their family
/// and auto-dispose variants (all end in `Notifier`).
bool isNotifierClass(InterfaceElement? element) => hasSupertype(
  element,
  (n) => n.endsWith('Notifier') && !_nonRiverpodNotifiers.contains(n),
);

/// The interface element declared by a class or mixin declaration.
InterfaceElement? declaredInterface(AstNode node) => switch (node) {
  ClassDeclaration() => node.declaredFragment?.element,
  MixinDeclaration() => node.declaredFragment?.element,
  _ => null,
};

/// The members of a class or mixin declaration.
List<ClassMember> membersOf(AstNode node) => switch (node) {
  ClassDeclaration() => node.body.members,
  MixinDeclaration() => node.body.members,
  _ => const [],
};

/// Whether [statement] always leaves the enclosing block (return, throw,
/// break or continue).
bool exits(Statement? statement) {
  switch (statement) {
    case null:
      return false;
    case ReturnStatement() || BreakStatement() || ContinueStatement():
      return true;
    case ExpressionStatement(:final expression):
      final e = unwrap(expression);
      return e is ThrowExpression || e is RethrowExpression;
    case Block(:final statements):
      return statements.any(exits);
    case IfStatement(:final thenStatement, :final elseStatement):
      return elseStatement != null &&
          exits(thenStatement) &&
          exits(elseStatement);
    default:
      return false;
  }
}

/// Whether [node] contains an `await` outside nested functions.
bool containsAwait(AstNode node) {
  final finder = _AwaitFinder();
  node.accept(finder);
  return finder.found;
}

class _AwaitFinder extends RecursiveAstVisitor<void> {
  bool found = false;

  @override
  void visitAwaitExpression(AwaitExpression node) {
    found = true;
  }

  @override
  void visitForStatement(ForStatement node) {
    if (node.awaitKeyword != null) found = true;
    super.visitForStatement(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}

/// Collects every asynchronous (non-generator) function body under a node,
/// including nested closures and local functions.
class AsyncBodyCollector extends RecursiveAstVisitor<void> {
  final List<FunctionBody> bodies = [];

  @override
  void visitBlockFunctionBody(BlockFunctionBody node) {
    if (node.isAsynchronous && !node.isGenerator) bodies.add(node);
    super.visitBlockFunctionBody(node);
  }

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) {
    if (node.isAsynchronous) bodies.add(node);
    super.visitExpressionFunctionBody(node);
  }
}
