class SourceException implements Exception {
  const SourceException(this.message);

  final String message;

  @override
  String toString() => message;
}
