import File_System
import JSON
import Path
import Standard_Library_Extensions_Test_Support
import Testing
import URI

@testable import Manifest_Loader
@testable import Manifest_Resolver

#if canImport(Darwin)
    import Darwin
#endif

@Suite
struct `Manifest.Resolver Tests` {
    @Suite(.timeLimit(.minutes(1))) struct Unit {}
    @Suite(.timeLimit(.minutes(1))) struct `Edge Case` {}
    @Suite(.hang) struct Integration {}

    struct Count: RawRepresentable, JSON.Coded {
        let rawValue: Swift.Int
    }

    struct Configuration: Sendable, Equatable {
        let value: Swift.Int
    }

    static func fileURIString(of path: File.Path) -> Swift.String {
        #if os(Windows)
            var uriPath = Swift.String(path.description.map { $0 == "\\" ? "/" : $0 })
            if !uriPath.hasPrefix("/") {
                uriPath = "/" + uriPath
            }
            return "file://" + uriPath
        #else
            return "file://" + path.description
        #endif
    }
}

extension `Manifest.Resolver Tests`.Unit {
    @Test
    func `Non-existent package root falls back to defaultConfiguration`() throws {
        let result = try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>
            .resolve(
                consumerPackageRoot: "/nonexistent/path/that/should/not/exist",
                filename: File.Path.Component(unchecked: "Lint.swift"),
                dependencies: [],
                defaultConfiguration: { `Manifest.Resolver Tests`.Configuration(value: 999) },
                buildConfiguration: { manifest, _ in
                    `Manifest.Resolver Tests`.Configuration(value: manifest.rawValue)
                }
            )
        #expect(result == `Manifest.Resolver Tests`.Configuration(value: 999))
    }
}

extension `Manifest.Resolver Tests`.Integration {
    @Test
    func `fetch reads file:// URI content from an existing file`() throws {
        let path = try File.Path.Temporary.unique(prefix: "swift-manifests-resolver-test-")
        defer {

            try? File.System.Delete.delete(at: path)
        }
        let content = "// parent: file:///nowhere\nlet manifest: Int = 42\n"
        try File(path).write.atomic(content)

        let uri = try URI(`Manifest.Resolver Tests`.fileURIString(of: path))
        var memo: [URI: Swift.String] = [:]
        let read = try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.fetch(
            uri,
            memo: &memo
        )
        #expect(read == content)
    }

    @Test
    func `fetch memoizes successive calls for the same URI (per-process)`() throws {
        let path = try File.Path.Temporary.unique(prefix: "swift-manifests-resolver-test-")
        defer {

            try? File.System.Delete.delete(at: path)
        }
        let content = "let manifest: Int = 7\n"
        try File(path).write.atomic(content)

        let uri = try URI(`Manifest.Resolver Tests`.fileURIString(of: path))
        var memo: [URI: Swift.String] = [:]

        let first = try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.fetch(
            uri,
            memo: &memo
        )
        #expect(first == content)
        #expect(memo[uri] == content)
        #expect(memo.count == 1)

        let mutated = "let manifest: Int = 99\n"
        try File(path).write.atomic(mutated)

        let second = try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>
            .fetch(uri, memo: &memo)
        #expect(second == content)
        #expect(memo.count == 1)
    }
}

extension `Manifest.Resolver Tests`.`Edge Case` {
    @Test
    func `fetch throws parentFetchFailed for a non-existent file:// URI`() throws {
        let path = try File.Path.Temporary.deterministic(
            prefix: "swift-manifests-resolver-test-",
            key: "fetchThrowsForMissingFile-DOES-NOT-EXIST",
            suffix: ".txt"
        )

        do throws(File.System.Delete.Error) {
            try File.System.Delete.delete(at: path)
        } catch {}

        let uri = try URI(`Manifest.Resolver Tests`.fileURIString(of: path))
        var memo: [URI: Swift.String] = [:]
        do throws(Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.Error) {
            _ = try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.fetch(
                uri,
                memo: &memo
            )
            Issue.record("expected fetch to throw .parentFetchFailed for missing file://")
        } catch {
            switch error {
            case .parentFetchFailed(let url, _, _):
                #expect(url == uri)

            default:
                Issue.record("unexpected error: \(error)")
            }
        }
    }
}

extension `Manifest.Resolver Tests`.Integration {
    typealias Resolver = Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>

    static func consumerRoot(key: Swift.String, manifest: Swift.String) throws -> Swift.String {
        let directory = try File.Path.Temporary.unique(prefix: "swift-manifests-resolver-\(key)-")
        let root = directory.description
        try Manifest.Loader._createDirectoryRecursive(at: directory)
        try Manifest.Loader._writeAtomic(manifest, to: try File.Path(root + "/Lint.swift"))
        return root
    }

    static func resolve(
        root: Swift.String,
        dependencies: [Manifest.Dependency]
    ) throws(Resolver.Error) -> `Manifest.Resolver Tests`.Configuration {
        try Resolver.resolve(
            consumerPackageRoot: root,
            filename: File.Path.Component(unchecked: "Lint.swift"),
            dependencies: dependencies,
            defaultConfiguration: { `Manifest.Resolver Tests`.Configuration(value: 999) },
            buildConfiguration: { manifest, _ in
                `Manifest.Resolver Tests`.Configuration(value: manifest.rawValue)
            }
        )
    }

    static func expectConsumerLoadFailed(
        root: Swift.String,
        dependencies: [Manifest.Dependency]
    ) {
        do throws(Resolver.Error) {
            let configuration = try resolve(root: root, dependencies: dependencies)
            Issue.record("Expected consumerLoadFailed, resolved \(configuration) instead")
        } catch {
            guard case .consumerLoadFailed = error else {
                Issue.record("Expected consumerLoadFailed, got \(error)")
                return
            }
        }
    }

    @Test
    func `a manifest with an unresolvable dependency throws consumerLoadFailed`() throws {
        let root = try Self.consumerRoot(key: "missing-dependency", manifest: "let manifest: Int = 1\n")
        Self.expectConsumerLoadFailed(
            root: root,
            dependencies: [
                Manifest.Dependency(
                    path: "/nonexistent/swift-manifests-missing-dependency",
                    name: "json",
                    product: "JSON",
                    imports: []
                )
            ]
        )
    }

    @Test
    func `a manifest that fails to compile throws consumerLoadFailed`() throws {
        let root = try Self.consumerRoot(key: "compile-error", manifest: "let manifest: Int = \"not an integer\"\n")
        Self.expectConsumerLoadFailed(root: root, dependencies: [])
    }

    #if !os(Windows)
        static let dependencyCheckouts: (json: Swift.String, fileSystem: Swift.String)? = {
            let checkouts = Self._checkoutsDirectoriesAboveTestImage()
            guard
                let json = Self._firstReadableDirectory(checkouts.map { $0 + "/json" }),
                let fileSystem = Self._firstReadableDirectory(checkouts.map { $0 + "/file-system" })
            else { return nil }
            return (json, fileSystem)
        }()

        @Test(
            .enabled(
                if: `Manifest.Resolver Tests`.Integration.dependencyCheckouts != nil,
                "json and file-system are checked out above the test image"
            )
        )
        func `a valid manifest still resolves through buildConfiguration`() throws {
            let (jsonPackagePath, fileSystemPackagePath) = try #require(Self.dependencyCheckouts)
            let root = try Self.consumerRoot(key: "valid", manifest: "import JSON\nstruct Count: RawRepresentable, JSON.Coded { let rawValue: Int }\nlet manifest = Count(rawValue: 7)\n")
            let configuration = try Self.resolve(
                root: root,
                dependencies: [
                    Manifest.Dependency(path: Path::Path(stringLiteral: jsonPackagePath), name: "json", product: "JSON", imports: []),
                    Manifest.Dependency(
                        path: Path::Path(stringLiteral: fileSystemPackagePath),
                        name: "file-system",
                        product: "File System",
                        imports: []
                    ),
                ]
            )
            #expect(configuration == `Manifest.Resolver Tests`.Configuration(value: 7))
        }
    #endif

    private static func _testImagePath() -> Swift.String? {
        #if canImport(Darwin)
            var info = unsafe Dl_info()
            guard unsafe dladdr(#dsohandle, &info) != 0, let name = unsafe info.dli_fname else { return nil }
            return unsafe Swift.String(cString: name)
        #else
            guard let executable = CommandLine.arguments.first, executable.hasPrefix("/") else { return nil }
            return executable
        #endif
    }

    private static func _checkoutsDirectoriesAboveTestImage() -> [Swift.String] {
        guard var directory = Self._testImagePath() else { return [] }
        var candidates: [Swift.String] = []
        while let slash = directory.lastIndex(of: "/"), slash != directory.startIndex {
            directory = Swift.String(directory[..<slash])
            candidates.append(directory + "/checkouts")
        }
        return candidates
    }

    private static func _firstReadableDirectory(_ candidates: [Swift.String]) -> Swift.String? {
        for candidate in candidates {
            do {
                let directory = try File.Directory(validating: candidate)
                _ = try directory.entries()
                return candidate
            } catch {
                continue
            }
        }
        return nil
    }
}

#if !os(Windows)
    extension `Manifest.Resolver Tests`.`Edge Case` {
        @Test
        func `an unreachable http parent is reported with the fetcher's exit code`() throws {
            let uri = try URI("http://127.0.0.1:1/Lint.swift")
            var memo: [URI: Swift.String] = [:]
            #expect {
                try `Manifest.Resolver Tests`.Integration.Resolver.fetch(uri, memo: &memo)
            } throws: { error in
                guard
                    case `Manifest.Resolver Tests`.Integration.Resolver.Error.parentFetchFailed(let url, let exitCode, _) =
                        error
                else { return false }
                return url == uri && exitCode == 7
            }
        }
    }
#endif

extension `Manifest.Resolver Tests`.`Edge Case` {
    @Test
    func `a parent that does not load is reported with its URL`() throws {
        let parentRoot = try `Manifest.Resolver Tests`.Integration.consumerRoot(
            key: "parent",
            manifest: "let manifest: Int = 1\n"
        )
        let parentURI = `Manifest.Resolver Tests`.fileURIString(of: try File.Path(parentRoot + "/Lint.swift"))
        let uri = try URI(parentURI)
        #expect {
            try `Manifest.Resolver Tests`.Integration.Resolver.parents(
                from: "// parent: \(parentURI)\n",
                filename: File.Path.Component(unchecked: "Lint.swift"),
                dependencies: []
            )
        } throws: { error in
            guard case `Manifest.Resolver Tests`.Integration.Resolver.Error.parentFetchFailed(let url, _, let stderr) = error
            else { return false }
            return url == uri && stderr.hasPrefix("manifest.load:")
        }
    }
}

extension `Manifest.Resolver Tests`.`Edge Case` {
    @Test
    func `a parent whose folder cannot be made is reported with its URL`() throws {
        let uri = try URI("file:///swift-manifests-resolver-test-blocked/Lint.swift")
        let blocked = try File.Path.Temporary.deterministic(
            prefix: "swift-manifests-parent-eval-",
            key: uri.value,
            suffix: ""
        )
        try File(blocked).write.atomic("a file where the folder belongs")
        defer {
            do { try File(blocked).delete.existing() } catch {}
        }

        #expect {
            try `Manifest.Resolver Tests`.Integration.Resolver.evalParent(
                content: "let manifest: Int = 1\n",
                url: uri,
                filename: File.Path.Component(unchecked: "Lint.swift"),
                dependencies: [],
                load: { _, _, _ throws(Manifest.Loader.Error) in `Manifest.Resolver Tests`.Count(rawValue: 1) }
            )
        } throws: { error in
            guard case `Manifest.Resolver Tests`.Integration.Resolver.Error.parentFetchFailed(let url, _, let stderr) = error
            else { return false }
            return url == uri && stderr.hasPrefix("temp dir:")
        }
    }
}

extension `Manifest.Resolver Tests`.`Edge Case` {
    @Test
    func `parent directive with an unsupported scheme is reported`() {
        #expect {
            try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.parseParent(
                in: "// parent: ftp://example.com/Lint.swift\nlet manifest: Int = 1\n"
            )
        } throws: { error in
            guard
                case Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.Error
                    .invalidParent(let directive, _) = error
            else { return false }
            return directive == "ftp://example.com/Lint.swift"
        }
    }

    @Test
    func `parents reports an unsupported parent scheme instead of ending the chain`() {
        #expect {
            try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.parents(
                from: "// parent: git://example.com/Lint.swift\nlet manifest: Int = 1\n",
                filename: File.Path.Component(unchecked: "Lint.swift"),
                dependencies: []
            )
        } throws: { error in
            guard
                case Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.Error
                    .invalidParent = error
            else { return false }
            return true
        }
    }

    @Test
    func `source without a parent directive has no parent`() throws {
        let parent = try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.parseParent(
            in: "let manifest: Int = 1\n"
        )
        #expect(parent == nil)
        let parents = try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.parents(
            from: "let manifest: Int = 1\n",
            filename: File.Path.Component(unchecked: "Lint.swift"),
            dependencies: []
        )
        #expect(parents.isEmpty)
    }

    @Test
    func `a parent directive that is no URI is reported`() {
        #expect {
            try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.parseParent(
                in: "// parent: https://[::1/Lint.swift\nlet manifest: Int = 1\n"
            )
        } throws: { error in
            guard
                case Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.Error
                    .invalidParent("https://[::1/Lint.swift", _) = error
            else { return false }
            return true
        }
    }

    @Test
    func `https parent directive parses as a URI`() throws {
        let parent = try Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>.parseParent(
            in: "// parent: https://example.com/Lint.swift\nlet manifest: Int = 1\n"
        )
        #expect(parent != nil)
    }
}

extension `Manifest.Resolver Tests`.`Edge Case` {
    @Test(arguments: [("file://", true), ("file:///", false)])
    func `only an empty path is refused as no path`(text: Swift.String, refused: Swift.Bool) throws {
        typealias Resolver = Manifest.Resolver<`Manifest.Resolver Tests`.Count, `Manifest.Resolver Tests`.Configuration>
        let uri = try URI(text)
        var memo: [URI: Swift.String] = [:]
        let error = #expect(throws: Resolver.Error.self) {
            try Resolver.fetch(uri, memo: &memo)
        }
        guard case .parentFetchFailed(_, _, let stderr) = error else {
            Issue.record("unexpected error: \(Swift.String(describing: error))")
            return
        }
        #expect((stderr == "URI has no path component") == refused)
    }
}
