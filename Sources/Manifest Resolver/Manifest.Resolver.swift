public import File_System
public import JSON
public import Manifest
internal import Manifest_Loader
internal import Process
internal import URI

extension Manifest {

    public enum Resolver<M: JSON.Coded, C>: Swift.Sendable {}
}

extension Manifest.Resolver {

    public static func parents(
        from consumerSource: Swift.String,
        filename: File.Path.Component,
        dependencies: [Manifest.Dependency]
    ) throws(Manifest.Resolver<M, C>.Error) -> [M] {
        guard let firstParentURI = try parseParent(in: consumerSource) else {
            return []
        }
        return try walk(startingAt: firstParentURI, filename: filename, dependencies: dependencies, load: load)
    }

    public static func resolve(
        consumerPackageRoot: Swift.String,
        filename: File.Path.Component,
        dependencies: [Manifest.Dependency],
        defaultConfiguration: () -> C,
        buildConfiguration: (M, C?) -> C
    ) throws(Manifest.Resolver<M, C>.Error) -> C {
        try resolve(
            consumerPackageRoot: consumerPackageRoot,
            filename: filename,
            dependencies: dependencies,
            defaultConfiguration: defaultConfiguration,
            buildConfiguration: buildConfiguration,
            load: load
        )
    }

    internal static func resolve(
        consumerPackageRoot: Swift.String,
        filename: File.Path.Component,
        dependencies: [Manifest.Dependency],
        defaultConfiguration: () -> C,
        buildConfiguration: (M, C?) -> C,
        load: (_ root: Swift.String, _ filename: File.Path.Component, _ dependencies: [Manifest.Dependency]) throws(Manifest.Loader.Error) -> M
    ) throws(Manifest.Resolver<M, C>.Error) -> C {
        let consumerPath: File.Path
        do throws(File.Path.Error) {
            consumerPath = try File.Path(consumerPackageRoot + "/" + filename.string)
        } catch {
            return defaultConfiguration()
        }
        guard let consumerSource = readSource(at: consumerPath) else {
            return defaultConfiguration()
        }

        let consumerManifest: M
        do throws(Manifest.Loader.Error) {
            consumerManifest = try load(consumerPackageRoot, filename, dependencies)
        } catch {
            throw .consumerLoadFailed(error)
        }

        guard let firstParentURI = try parseParent(in: consumerSource) else {
            return buildConfiguration(consumerManifest, nil)
        }

        let parentChain = try walk(startingAt: firstParentURI, filename: filename, dependencies: dependencies, load: load)

        var current: C? = nil
        for parentManifest in parentChain {
            current = buildConfiguration(parentManifest, current)
        }
        return buildConfiguration(consumerManifest, current)
    }

    private static func load(
        _ root: Swift.String,
        _ filename: File.Path.Component,
        _ dependencies: [Manifest.Dependency]
    ) throws(Manifest.Loader.Error) -> M {
        try Manifest.Loader.load(M.self, from: root, named: filename, binding: "manifest", dependencies: dependencies)
    }
}

extension Manifest.Resolver {

    @inline(__always)
    private static func readSource(at path: File.Path) -> Swift.String? {
        do {
            let bytes: [Byte] = try File(path).read.bytes()
            return Swift.String(decoding: bytes, as: UTF8.self)
        } catch {
            return nil
        }
    }

    @inline(__always)
    internal static func parseParent(
        in source: Swift.String
    ) throws(Manifest.Resolver<M, C>.Error) -> URI? {
        guard let urlBytes = Manifest.Parent.scan(in: source) else {
            return nil
        }
        let urlString = Swift.String(decoding: urlBytes, as: UTF8.self)
        guard
            urlBytes.starts(with: "http://".utf8)
                || urlBytes.starts(with: "https://".utf8)
                || urlBytes.starts(with: "file://".utf8)
        else {
            throw .invalidParent(directive: urlString, reason: "only http://, https:// and file:// parents are supported")
        }
        do throws(IETF.RFC.`3986`.Error) {
            return try URI(urlString)
        } catch {
            throw .invalidParent(directive: urlString, reason: "\(error)")
        }
    }

}

extension Manifest.Resolver {

    @inline(__always)
    internal static func walk(
        startingAt rootURL: URI,
        filename: File.Path.Component,
        dependencies: [Manifest.Dependency],
        load: (_ root: Swift.String, _ filename: File.Path.Component, _ dependencies: [Manifest.Dependency]) throws(Manifest.Loader.Error) -> M
    ) throws(Manifest.Resolver<M, C>.Error) -> [M] {
        var visited: Set<URI> = []
        var visitedOrder: [URI] = []
        var memo: [URI: Swift.String] = [:]
        var chain: [M] = []
        var currentURI: URI? = rootURL
        var depth = 0

        while let uri = currentURI {
            if visited.contains(uri) {
                throw .parentChainCycle(visited: visitedOrder, at: uri)
            }
            visited.insert(uri)
            visitedOrder.append(uri)
            depth += 1
            if depth > 16 {
                throw .parentChainTooDeep(depth: depth)
            }
            let content = try fetch(uri, memo: &memo)
            let parentManifest = try evalParent(
                content: content,
                url: uri,
                filename: filename,
                dependencies: dependencies,
                load: load
            )
            chain.append(parentManifest)

            currentURI = try parseParent(in: content)
        }

        chain.reverse()
        return chain
    }
}

extension Manifest.Resolver {

    @inline(__always)
    internal static func fetch(
        _ uri: URI,
        memo: inout [URI: Swift.String],
        run: (Process.Spawn.Configuration) throws(Process.Error) -> Process.Output = curl
    ) throws(Manifest.Resolver<M, C>.Error) -> Swift.String {
        if let cached = memo[uri] {
            return cached
        }
        let content: Swift.String =
            if uri.scheme?.value == "file" {
                try fetchFile(uri)
            } else {
                try fetchHTTP(uri, run: run)
            }
        memo[uri] = content
        return content
    }

    @inline(__always)
    private static func fetchFile(
        _ uri: URI
    ) throws(Manifest.Resolver<M, C>.Error) -> Swift.String {
        let uriPath = uri.path
        guard uriPath.isAbsolute else {
            throw .parentFetchFailed(
                url: uri,
                exitCode: -1,
                stderr: "URI has no path component"
            )
        }
        let pathString: Swift.String
        #if os(Windows)

            if let first = uriPath.segments.first,
                first.count == 2,
                first.hasSuffix(":")
            {
                pathString = uriPath.segments.joined(separator: "/")
            } else {
                pathString = "/" + uriPath.segments.joined(separator: "/")
            }
        #else
            pathString = "/" + uriPath.segments.joined(separator: "/")
        #endif
        do {
            let filePath = try File.Path(pathString)
            let bytes: [Byte] = try File(filePath).read.bytes()
            return Swift.String(decoding: bytes, as: UTF8.self)
        } catch {
            throw .parentFetchFailed(url: uri, exitCode: -1, stderr: "\(error)")
        }
    }

    @inline(__always)
    internal static func fetchHTTP(
        _ uri: URI,
        run: (Process.Spawn.Configuration) throws(Process.Error) -> Process.Output
    ) throws(Manifest.Resolver<M, C>.Error) -> Swift.String {
        let output: Process.Output
        do throws(Process.Error) {
            output = try run(
                Process.Spawn.Configuration(
                    executable: "/usr/bin/curl",
                    arguments: ["-fsSL", uri.value],
                    stdout: .pipe,
                    stderr: .pipe
                )
            )
        } catch {
            throw .parentFetchFailed(url: uri, exitCode: -1, stderr: "spawn: \(error)")
        }

        let exitCode: Swift.Int32
        switch output.status {
        case .exited(code: 0): return Swift.String(decoding: output.stdout ?? [], as: UTF8.self)
        case .exited(let code): exitCode = code
        case .signaled(let signal), .stopped(let signal): exitCode = Swift.Int32(clamping: -Swift.Int64(signal))
        }
        throw .parentFetchFailed(url: uri, exitCode: exitCode, stderr: Swift.String(decoding: output.stderr ?? [], as: UTF8.self))
    }

    internal static func curl(_ configuration: Process.Spawn.Configuration) throws(Process.Error) -> Process.Output {
        try Process.Spawn.run(configuration)
    }
}

extension Manifest.Resolver {

    @inline(__always)
    internal static func evalParent(
        content: Swift.String,
        url uri: URI,
        filename: File.Path.Component,
        dependencies: [Manifest.Dependency],
        load: (_ root: Swift.String, _ filename: File.Path.Component, _ dependencies: [Manifest.Dependency]) throws(Manifest.Loader.Error) -> M
    ) throws(Manifest.Resolver<M, C>.Error) -> M {
        let tempDirectory: File.Path
        do {
            tempDirectory = try File.Path.Temporary.deterministic(
                prefix: "swift-manifests-parent-eval-",
                key: uri.value,
                suffix: ""
            )
            try File.Directory(tempDirectory).create.recursive()
        } catch {
            throw .parentFetchFailed(
                url: uri,
                exitCode: 0,
                stderr: "temp dir: \(error)"
            )
        }
        let tempDirectoryString = tempDirectory.description
        let tempFilePathString = tempDirectoryString + "/" + filename.string

        do {
            let filePath = try File.Path(tempFilePathString)
            try File(filePath).write.atomic(content)
        } catch {
            throw .parentFetchFailed(
                url: uri,
                exitCode: 0,
                stderr: "write temp \(filename): \(error)"
            )
        }

        do throws(Manifest.Loader.Error) {
            return try load(tempDirectoryString, filename, dependencies)
        } catch {
            throw .parentFetchFailed(
                url: uri,
                exitCode: 0,
                stderr: "manifest.load: \(error)"
            )
        }
    }
}
