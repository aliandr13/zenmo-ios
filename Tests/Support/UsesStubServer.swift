import Testing

/// Parent of every suite that uses `StubServer`. The URL stub is global (`URLProtocol` is registered by class), so
/// these suites must not run in parallel with each other: `.serialized` here applies to every suite nested in it.
@Suite(.serialized)
enum UsesStubServer {}
