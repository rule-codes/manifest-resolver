# manifest-resolver

Use this package when a configuration manifest inherits from parent manifests and you need one configuration from the whole chain. Start from `Manifest.Resolver<M, C>.resolve` or `Manifest.Resolver.walkParents(from:filename:dependencies:)`. Each manifest is evaluated with manifest-loader.

## Laws

- `Manifest.Resolver<M, C>` returns `defaultConfiguration` when the consumer's manifest file can't be read. It always evaluates the value bound to `manifest`, in the consumer and in every parent.
- A parent directive is followed only when its value starts with `http://`, `https://` or `file://` and parses as a URI. Any other value is treated as no parent and ends the chain without an error.
- Parents are fetched with `/usr/bin/curl` for HTTP and read directly for `file://`, and each is evaluated with the consumer's dependencies. A URI already seen in the chain is a cycle, and a chain longer than 16 parents is too deep. Any failure to fetch or evaluate a parent is reported as a parent fetch failure, while a failure in the consumer's own manifest is reported as a consumer load failure.
- `buildConfiguration` folds from the farthest ancestor to the consumer. The farthest ancestor receives nil, and each later manifest receives the result so far. `Manifest.Resolver.walkParents(from:filename:dependencies:)` returns the ancestors in that same order, farthest first.
