enum QbtErrorKind {
  network,
  timeout,
  auth,
  banned,
  forbidden,
  tls,
  notFound,
  unsupported,
  badRequest,
  conflict,
  server,
  parse,
  unknown,
}

/// Structured error surfaced by [QbtClient]. UI code narrows on [kind]
/// instead of scraping strings.
class QbtException implements Exception {
  const QbtException(
    this.kind,
    this.message, {
    this.statusCode,
    this.retryable = false,
    this.cause,
  });

  final QbtErrorKind kind;
  final String message;
  final int? statusCode;
  final bool retryable;
  final Object? cause;

  bool get isAuthFailure =>
      kind == QbtErrorKind.auth || kind == QbtErrorKind.forbidden || kind == QbtErrorKind.banned;

  String get title {
    switch (kind) {
      case QbtErrorKind.network:
        return 'Cannot reach qBittorrent';
      case QbtErrorKind.timeout:
        return 'Connection timed out';
      case QbtErrorKind.auth:
        return 'Sign-in failed';
      case QbtErrorKind.banned:
        return 'Too many failed attempts';
      case QbtErrorKind.forbidden:
        return 'Access denied';
      case QbtErrorKind.tls:
        return 'TLS certificate problem';
      case QbtErrorKind.notFound:
        return 'Not found';
      case QbtErrorKind.unsupported:
        return 'Not supported by this qBittorrent version';
      case QbtErrorKind.badRequest:
        return 'Invalid request';
      case QbtErrorKind.conflict:
        return 'Request could not be completed';
      case QbtErrorKind.server:
        return 'qBittorrent server error';
      case QbtErrorKind.parse:
        return 'Unexpected response';
      case QbtErrorKind.unknown:
        return 'Something went wrong';
    }
  }

  @override
  String toString() => message;
}

String describeError(Object error) {
  if (error is QbtException) {
    return error.message.isEmpty ? error.title : error.message;
  }
  return error.toString();
}
