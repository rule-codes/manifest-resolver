#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import File_System
    import Manifest_Resolver
    import Testing

    extension Allocations {
        @Test func `Manifest.Resolver without a parent counts its calls`() {
            let filename = File.Path.Component(unchecked: "Lint.swift")
            Self.record("Manifest.Resolver.parents(from:filename:dependencies:)", expected: 2) {
                do { Benchmark.consume(try Manifest.Resolver<Swift.Int, Swift.Int>.parents(from: "let manifest: Int = 1", filename: filename, dependencies: [])) } catch {}
            }
            Self.record("Manifest.Resolver.resolve(consumerPackageRoot:filename:dependencies:defaultConfiguration:buildConfiguration:)", expected: 2) {
                do {
                    Benchmark.consume(
                        try Manifest.Resolver<Swift.Int, Swift.Int>.resolve(
                            consumerPackageRoot: "/nonexistent",
                            filename: filename,
                            dependencies: [],
                            defaultConfiguration: { 0 },
                            buildConfiguration: { manifest, _ in manifest }
                        )
                    )
                } catch {}
            }
        }
    }
#endif
