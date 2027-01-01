import File_System
import JSON
import Path
import Process
import Standard_Library_Extensions_Test_Support
import Testing
import URI

@testable import Manifest_Loader
@testable import Manifest_Resolver

@Suite(.hang)
struct `Manifest.Resolver Chain Tests` {
    struct Count: RawRepresentable, JSON.Coded, Equatable {
        let rawValue: Swift.Int
    }

    typealias Resolver = Manifest.Resolver<Count, [Swift.Int]>

    static let filename = File.Path.Component(unchecked: "Lint.swift")

    struct Folder {
        let root: Swift.String

        init() throws {
            let directory = try File.Path.Temporary.unique(prefix: "swift-manifests-resolver-chain-")
            try File.Directory(directory).create.recursive()
            root = directory.description
        }

        func uri(_ name: Swift.String) throws -> URI {
            try URI(`Manifest.Resolver Tests`.fileURIString(of: try File.Path(root + "/" + name)))
        }

        func write(_ number: Swift.Int, parent: Swift.String?, as name: Swift.String) throws {
            let directive = try parent.map { "// parent: \(try uri($0).value)\n" } ?? ""
            try File(try File.Path(root + "/" + name)).write.atomic(directive + "\(number)")
        }
    }

    static func number(
        in root: Swift.String,
        _: File.Path.Component,
        _: [Manifest.Dependency]
    ) throws(Manifest.Loader.Error) -> Count {
        do {
            let bytes: [Byte] = try File(try File.Path(root + "/Lint.swift")).read.bytes()
            let last = Swift.String(decoding: bytes, as: UTF8.self).split(separator: "\n").last
            return Count(rawValue: try #require(last.flatMap { Swift.Int($0) }))
        } catch {
            throw .invalidInput(reason: "\(error)")
        }
    }

    static func resolve(
        _ root: Swift.String,
        load: (Swift.String, File.Path.Component, [Manifest.Dependency]) throws(Manifest.Loader.Error) -> Count = Self.number
    ) throws(Resolver.Error) -> [Swift.Int] {
        try Resolver.resolve(
            consumerPackageRoot: root,
            filename: filename,
            dependencies: [],
            defaultConfiguration: { [] },
            buildConfiguration: { manifest, parent in (parent ?? [0]) + [manifest.rawValue] },
            load: load
        )
    }

    @Test
    func `each manifest is built on its parent, the furthest one first`() throws {
        let folder = try Folder()
        try folder.write(1, parent: nil, as: "far")
        try folder.write(2, parent: "far", as: "near")
        try folder.write(3, parent: "near", as: "Lint.swift")
        #expect(try Self.resolve(folder.root) == [0, 1, 2, 3])
    }

    @Test
    func `a manifest without a parent is built alone`() throws {
        let folder = try Folder()
        try folder.write(7, parent: nil, as: "Lint.swift")
        #expect(try Self.resolve(folder.root) == [0, 7])
    }

    @Test
    func `a folder whose path cannot be a path has the default`() throws {
        #expect(try Self.resolve("a\0b") == [])
    }

    @Test
    func `a manifest that does not load gives the loader's reason`() throws {
        let folder = try Folder()
        try folder.write(7, parent: nil, as: "Lint.swift")
        let reason = Manifest.Loader.Error.invalidInput(reason: "none")
        #expect(throws: Resolver.Error.consumerLoadFailed(reason)) {
            try Self.resolve(folder.root) { _, _, _ throws(Manifest.Loader.Error) in throw reason }
        }
    }

    @Test
    func `a chain that comes back to a manifest names the ones it passed`() throws {
        let folder = try Folder()
        try folder.write(1, parent: "b", as: "a")
        try folder.write(2, parent: "a", as: "b")
        let (a, b) = (try folder.uri("a"), try folder.uri("b"))
        #expect(throws: Resolver.Error.parentChainCycle(visited: [a, b], at: a)) {
            try Resolver.walk(startingAt: a, filename: Self.filename, dependencies: [], load: Self.number)
        }
    }

    @Test
    func `a chain has at most sixteen parents`() throws {
        let folder = try Folder()
        for number in 1...17 { try folder.write(number, parent: number == 1 ? nil : "\(number - 1)", as: "\(number)") }
        let chain = try Resolver.walk(startingAt: try folder.uri("16"), filename: Self.filename, dependencies: [], load: Self.number)
        #expect(chain.map(\.rawValue) == Swift.Array(1...16))
        #expect(throws: Resolver.Error.parentChainTooDeep(depth: 17)) {
            try Resolver.walk(startingAt: try folder.uri("17"), filename: Self.filename, dependencies: [], load: Self.number)
        }
    }

    @Test
    func `a parent that cannot be written for its build is reported with its URL`() throws {
        let folder = try Folder()
        let uri = try folder.uri("parent")
        let build = try File.Path.Temporary.deterministic(prefix: "swift-manifests-parent-eval-", key: uri.value, suffix: "")
        try File.Directory(try File.Path(build.description + "/Lint.swift/occupied")).create.recursive()
        let error = #expect(throws: Resolver.Error.self) {
            try Resolver.evalParent(content: "1", url: uri, filename: Self.filename, dependencies: [], load: Self.number)
        }
        guard case .parentFetchFailed(uri, 0, let reason) = error else {
            Issue.record("unexpected error: \(Swift.String(describing: error))")
            return
        }
        #expect(reason.hasPrefix("write temp Lint.swift:"))
    }

    @Test
    func `what curl writes is the parent`() throws {
        let uri = try URI("https://example.com/chain/Lint.swift")
        let content = try Resolver.fetchHTTP(uri) { configuration in
            #expect(configuration.arguments == ["-fsSL", uri.value])
            #expect(configuration.stdout == .pipe && configuration.stderr == .pipe)
            return Process.Output(status: .exited(code: 0), stdout: Swift.Array("let manifest = 1".utf8))
        }
        #expect(content == "let manifest = 1")
        #expect(try Resolver.fetchHTTP(uri) { _ in Process.Output(status: .exited(code: 0)) }.isEmpty)
    }

    @Test
    func `a parent on the network is asked for once`() throws {
        let uri = try URI("https://example.com/once/Lint.swift")
        var memo: [URI: Swift.String] = [:]
        var asked = 0
        for _ in 0..<2 {
            let content = try Resolver.fetch(uri, memo: &memo) { _ in
                asked += 1
                return Process.Output(status: .exited(code: 0), stdout: Swift.Array("7".utf8))
            }
            #expect(content == "7")
        }
        #expect(asked == 1)
    }

    @Test(arguments: [(Process.Status.exited(code: 22), Swift.Int32(22)), (.signaled(signal: 9), -9), (.stopped(signal: 19), -19)])
    func `a curl that fails gives its exit code, or its signal below zero, and its words`(status: Process.Status, code: Swift.Int32) throws {
        let uri = try URI("https://example.com/status/Lint.swift")
        #expect(throws: Resolver.Error.parentFetchFailed(url: uri, exitCode: code, stderr: "404")) {
            try Resolver.fetchHTTP(uri) { _ in Process.Output(status: status, stderr: Swift.Array("404".utf8)) }
        }
        #expect(throws: Resolver.Error.parentFetchFailed(url: uri, exitCode: code, stderr: "")) {
            try Resolver.fetchHTTP(uri) { _ in Process.Output(status: status) }
        }
    }

    @Test
    func `a curl that cannot be started is reported`() throws {
        let uri = try URI("https://example.com/start/Lint.swift")
        let refusal = Process.Error.executableNotFound("curl")
        #expect(throws: Resolver.Error.parentFetchFailed(url: uri, exitCode: -1, stderr: "spawn: \(refusal)")) {
            try Resolver.fetchHTTP(uri) { _ throws(Process.Error) in throw refusal }
        }
    }
}
