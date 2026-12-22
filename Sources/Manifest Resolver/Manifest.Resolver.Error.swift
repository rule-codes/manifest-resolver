public import Manifest_Loader
public import URI

extension Manifest.Resolver {

    public enum Error: Swift.Error {

        case parentFetchFailed(url: URI, exitCode: Swift.Int32, stderr: Swift.String)

        case parentChainCycle(visited: [URI], at: URI)

        case parentChainTooDeep(depth: Swift.Int)

        case consumerLoadFailed(Manifest.Loader.Error)

        case invalidParent(directive: Swift.String, reason: Swift.String)
    }
}

extension Manifest.Resolver.Error: Swift.Equatable where M: Swift.Equatable, C: Swift.Equatable {}
extension Manifest.Resolver.Error: Swift.Hashable where M: Swift.Hashable, C: Swift.Hashable {}
