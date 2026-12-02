import SwiftUI
import AIKitElements

struct CodeBlockDemoView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      CodeBlock(
        """
        public actor CacheStore<Key: Hashable & Sendable, Value: Sendable> {
          private var storage: [Key: Value] = [:]

          public func value(for key: Key) -> Value? {
            storage[key]
          }
        }
        """,
        language: "swift",
        title: "CacheStore.swift"
      )

      CodeBlock(
        """
        @@ -12,3 +12,4 @@
        -  let value = try await loader()
        +  if let task = inFlight[key] { return try await task.value }
        +  let value = try await loader()
        """,
        language: "diff",
        title: "CacheStore.swift"
      )

      CodeBlock("error: cannot find 'inFlight' in scope", isError: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

