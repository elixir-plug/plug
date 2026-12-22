# Changelog

## v1.21.0 (2026-12-22)

### Backwards incompatible changes

For security reasons, we are changing the defaults for parsing:

  * [Plug.Parsers.JSON] Lower the default `:length` from 8MB to 1MB, in line with the urlencoded parser. `:max_parse_heap_size` still applies on top of it
  * [Plug.Parsers.MULTIPART] `:length` now limits only the parts kept in memory (parts without a filename and the headers of all parts) and its default is lowered from 8MB to 1MB. Uploaded files are limited by the new `:file_length` option. When only `:length` is given, `:file_length` defaults to `:length` and a warning is emitted
  * [Plug.Upload] Check the temporary directory uploads are written to belong to the same user running the Erlang VM. This changes how upload directories are structured (which should be transparent for most users) (CVE-2026-155471)

### Enhancements

  * [Plug] Improve compatibility with hot-code swapping long running connections
  * [Plug.Conn.Status] Use the RFC 9110 reason phrases for 413, 414, and 416, keeping the previous atoms as aliases
  * [Plug.CSRFProtection] Treat the safe idempotent HTTP QUERY method (RFC 10008) as unprotected
  * [Plug.Parsers] Parse request bodies for the HTTP QUERY method (RFC 10008)
  * [Plug.Parsers.MULTIPART] Add `:file_length` to limit uploaded files separately from `:length`. It defaults to 8MB, or to `:length` if only `:length` is given
  * [Plug.Router] Add the `query/3` macro for routing HTTP QUERY (RFC 10008) requests
  * [Plug.Router] Support a trailing `*` in `:host` to match any remaining bytes, such as `host: "appname-*"`
  * [Plug.Static] Use weak comparison and accept lists and `*` in `If-None-Match`

### Bug fixes

  * [Plug.Conn] Raise in `upgrade_adapter/3` if the adapter returns any error tuple
  * [Plug.Static] Ignore `Range` unless `If-Range` matches the ETag

### Optimizations

  * [Plug.Conn] Optimize header validation
  * [Plug.Conn.Cookies] Avoid sub-binary allocations and backtracking when decoding cookies
  * [Plug.Conn.Query] Avoid redundant nesting checks when splitting keys
  * [Plug.Conn.Utils] Avoid per-byte binary construction and backtracking in `token/1`
  * [Plug.HTML] Optimize HTML escaping
  * [Plug.MethodOverride] Optimize method overriding
  * [Plug.Router] Optimize path splitting
  * [Plug.Static] Optimize path validation and encoding negotiation

## v1.20.6 (2026-12-12)

### Bug fixes

  * [Plug.CSRFProtection] Raise in `get_csrf_token_for/1` for URLs which browsers may resolve to a different host, instead of returning a generic token
  * [Plug.Conn] Handle escaped quotes when splitting parameters in `params/1`
  * [Plug.Parsers.MULTIPART] Reject line breaks in multipart part header names and values

## v1.20.5 (2026-12-10)

### Security

  * [Plug.Conn.Query] Limit the amount of parameters parsed in a query (CVE-2026-130409)
  * [Plug.Parsers.JSON] Limit the amount of heap memory used when decoding (CVE-2026-130409)
  * [Plug.Parsers.MULTIPART] Limit the amount of headers in each multipart (CVE-2026-135639)

### Deprecations

  * [Plug.Conn.Query] `decode/4` is deprecated in favor of `decode/3`
  * [Plug.Parsers.MULTIPART] `multipart_to_params` must be a module for streaming decoding rather than a MFA

## v1.20.4 (2026-11-17)

### Security

  * [Plug.Parsers.MULTIPART] Count empty headers towards the length limit (CVE-2026-120287)

## v1.20.3 (2026-07-09)

### Security

  * [Plug.Parsers.MULTIPART] Count files and skipped multipart parts towards the length limit (CVE-2026-56814)
  * [Plug.Conn.Cookies] Raise if `;` is present in cookie attributes (CVE-2026-56813)

## v1.20.2 (2026-06-30)

### Bug fixes

  * [Plug.Conn] Set state to `:set_upgrade` and status to 101 when running `before_send` callbacks for upgrades

## v1.20.1 (2026-06-23)

### Bug fixes

  * [Plug.Conn] Fix `inform`/`inform!` when atoms are given as header keys

## v1.20.0 (2026-06-23)

This release requires Elixir v1.15+.

### Enhancements

  * [Plug.RequestId] Make request ID generation configurable
  * [Plug.Test] Support `:sign` and `:encrypt` options in `put_req_cookie/4`

### Bug fixes

  * [Plug.Conn] Run `before_send` callbacks before `upgrade_adapter/3`
  * [Plug.Debugger] Raise if Elixir is compiled without source information
  * [Plug.RewriteOn] Rewrite the protocol to HTTPS when `x-forwarded-proto` is `wss`
  * [Plug.Static] Return 416 for invalid range requests
  * [Plug.Static] Fix `:raise_on_missing_only` raising on non-matching paths with colons

### Optimizations

  * [Plug.Conn.Cookies] Optimize cookie parsing
  * [Plug.Conn.Cookies] Optimize cookie encoding
  * [Plug.Conn.Utils] Optimize `validate_utf8!/3`
  * [Plug.Conn.Utils] Optimize splitting by semicolons
  * [Plug.Router] Optimize host matching

## v1.19.5 (2026-07-09)

### Security

  * [Plug.Parsers.MULTIPART] Count files and skipped multipart parts towards the length limit (CVE-2026-56814)
  * [Plug.Conn.Cookies] Raise if `;` is present in cookie attributes (CVE-2026-56813)

## v1.19.4 (2026-06-30)

### Bug fixes

  * [Plug.Conn] Allow atom header keys on `inform`

## v1.19.3 (2026-06-23)

### Security

  * [Plug.Conn.Query] Force a maximum depth when decoding queries (CVE-2026-54892)

### Bug fixes

  * [Plug.Conn] Validate headers on `inform`
  * [Plug.Static] Enforce size on range requests

## v1.19.2 (2026-05-14)

### Security

  * [Plug.Parsers.MULTIPART] Consider overall length when decoding multipart headers

## v1.19.1 (2025-12-09)

### Bug fixes

  * [Plug.SSL] Fix `cypher_suite: :strong` compatibility

## v1.19.0 (2025-12-08)

This release requires Elixir v1.14+ and it bumps the recommended :strong and :compatible SSL/TLS ciphers suite to align with modern security standards, prioritizing TLS 1.3 and 1.2. Support for the insecure TLS 1.0 and 1.1 protocols are removed in accordance with RFC 8996.

### Enhancements

  * [Plug.Router] Allow colon for named segments to be escaped
  * [Plug.SSL] Prioritize TLS 1.3 and 1.2 ciphers
  * [Plug.SSL] Allow excluding redirects based on hosts, paths, or the connection
  * [Plug.Static] Add `:raise_on_missing_only`
  * [Plug.Upload] Partition the uploader to improve performance
  * [Plug.Upload] Add API for deleting files

### Deprecations

  * [Plug.Conn.Adapter] Deprecate `:owner` field

## v1.18.5 (2026-07-09)

### Security

  * [Plug.Parsers.MULTIPART] Count files and skipped multipart parts towards the length limit (CVE-2026-56814)
  * [Plug.Conn.Cookies] Raise if `;` is present in cookie attributes (CVE-2026-56813)

## v1.18.4 (2026-06-30)

### Bug fixes

  * [Plug.Conn] Allow atom header keys on `inform`

## v1.18.3 (2026-06-23)

### Security

  * [Plug.Conn.Query] Force a maximum depth when decoding queries (CVE-2026-54892)

### Bug fixes

  * [Plug.Conn] Validate headers on `inform`
  * [Plug.Static] Enforce size on range requests

## v1.18.2 (2026-05-14)

### Security

  * [Plug.Parsers.MULTIPART] Consider overall length when decoding multipart headers

## v1.18.1 (2025-07-01)

### Enhancements

  * [Plug.Debugger] Do not include code snippets in rendered markdown
  * [Plug.RewriteOn] Add support to rewrite nonstandard headers

## v1.18.0 (2025-05-28)

### Enhancements

  * [Plug.Conn] Define optional `get_sock_data/1` and `get_ssl_data/1` callbacks
  * [Plug.RequestID] Allow metadata key to be customizable
  * [Plug.Router] Allow match to dispatch to function plugs

## v1.17.4 (2026-07-09)

### Security

  * [Plug.Parsers.MULTIPART] Count files and skipped multipart parts towards the length limit (CVE-2026-56814)
  * [Plug.Conn.Cookies] Raise if `;` is present in cookie attributes (CVE-2026-56813)

## v1.17.3 (2026-06-30)

### Bug fixes

  * [Plug.Conn] Allow atom header keys on `inform`

## v1.17.2 (2026-06-23)

### Security

  * [Plug.Conn.Query] Force a maximum depth when decoding queries (CVE-2026-54892)

### Bug fixes

  * [Plug.Conn] Validate headers on `inform`
  * [Plug.Static] Enforce size on range requests

## v1.17.1 (2026-05-14)

### Security

  * [Plug.Parsers.MULTIPART] Consider overall length when decoding multipart headers

## v1.17.0 (2025-03-14)

### Enhancements

  * [Plug.Debugger] Add dark mode and other UI improvements
  * [Plug.Debugger] Link `Module.function/arity` to hexdocs in exception messages
  * [Plug.Debugger] Support `__RELATIVEFILE__` to `PLUG_EDITOR` replacements
  * [Plug.SSL] Add SSL validation support for `certs_keys`

### Deprecations

  * [Plug.Conn.Adapter] Make `push` an optional callback as it is no longer supported by browsers
  * [Plug.Conn] Deprecate `req_cookies`, `cookies`, and `resp_cookies` fields in favor of functions
  * [Plug.Conn] Deprecate `owner` field. Tracking responses is now part of adapters
  * [Plug.Test] Deprecate `use Plug.Test` in favor of imports

## v1.16.6 (2026-07-09)

### Security

  * [Plug.Parsers.MULTIPART] Count files and skipped multipart parts towards the length limit (CVE-2026-56814)
  * [Plug.Conn.Cookies] Raise if `;` is present in cookie attributes (CVE-2026-56813)

## v1.16.5 (2026-06-30)

### Bug fixes

  * [Plug.Conn] Allow atom header keys on `inform`

## v1.16.4 (2026-06-23)

### Security

  * [Plug.Conn.Query] Force a maximum depth when decoding queries (CVE-2026-54892)

### Bug fixes

  * [Plug.Conn] Validate headers on `inform`
  * [Plug.Static] Enforce size on range requests

## v1.16.3 (2026-05-14)

### Security

  * [Plug.Parsers.MULTIPART] Consider overall length when decoding multipart headers

## v1.16.2 (2025-03-14)

### Bug fixes

  * Avoid XSS injection in the debug error page

## v1.16.1 (2024-06-20)

### Enhancements

  * Optimize cookie parsing by 10x (10x faster, 10x less memory) on Erlang/OTP 26+

## v1.16.0 (2024-05-18)

### Enhancements

  * Support x-forwarded-for in Plug.RewriteOn
  * Support MFArgs in Plug.RewriteOn
  * Add immutable directive to versioned requests in `Plug.Static`
  * Support disabling MIME type handling in `Plug.Static`

### Bug fixes

  * Fix bug with discarded connection state in `Plug.Debugger`
  * Parse media types with underscores in them
  * Do not crash on `max_age` set to nil (for consistency)

## v1.15.5 (2026-06-23)

### Security

  * [Plug.Conn.Query] Force a maximum depth when decoding queries (CVE-2026-54892)

### Bug fixes

  * [Plug.Conn] Validate headers on `inform`
  * [Plug.Static] Enforce size on range requests

## v1.15.4 (2026-05-14)

### Security

  * [Plug.Parsers.MULTIPART] Consider overall length when decoding multipart headers

## v1.15.3 (2024-01-16)

### Enhancements

  * Allow setting the port on the connection in tests
  * Allow returning `{:ok, payload}` on inform
  * Allow custom exceptions in `validate_utf8` option
  * Allow skipping sent body on chunked replies

## v1.15.2 (2023-11-14)

### Enhancements

  * Add `:assign_as` option to `Plug.RequestId`
  * Improve performance of `Plug.RequestId`
  * Avoid clashes between Plug nodes
  * Add specs to `Plug.BasicAuth`
  * Fix a bug with non-string `_method` body parameters in `Plug.MethodOverride`

## v1.15.1 (2023-10-06)

### Enhancements

  * Relax requirement on `plug_crypto`

## v1.15.0 (2023-10-01)

### Enhancements

  * Add `Plug.Conn.get_session/3` for default value
  * Allow `Plug.SSL.configure/1` to accept all :ssl options
  * Optimize query decoding by 15% to 45% - this removes the previously deprecated `:limit` MFA and `:include_unnamed_parts_at` from MULTIPART. This may be backwards incompatible for applications that were relying on ambiguous arguments, such as `user[][key]=1&user[][key]=2`, which has unspecified parsing behaviour

## v1.14.2 (2023-03-23)

### Bug fixes

  * Properly deprecate `Plug.Adapters.Cowboy` before removal

## v1.14.1 (2023-03-17)

### Enhancements

  * Add `nest_all_json` option to JSON parser
  * Make action on Plug.Debugger page look like a button
  * Better formatting of exceptions on the error page
  * Provide stronger response header validation

## v1.14.0 (2022-10-31)

Require Elixir v1.10+.

### Enhancements

  * Add `Plug.Conn.prepend_req_headers/2` and `Plug.Conn.merge_req_headers/2`
  * Support adapter upgrades with `Plug.Conn.upgrade_adapter/3`
  * Add "Copy to Markdown" button in exception page
  * Support exclusive use of tlsv1.3

### Bug fixes

  * Make sure last parameter works within maps

### Deprecations

  * Deprecate server pushes as they are no longer supported by browsers

## v1.13.6 (2022-04-14)

### Bug fixes

  * Fix compile-time dependencies in Plug.Builder

## v1.13.5 (2022-04-11)

### Enhancements

  * Support `:via` in `Plug.Router.forward/2`

### Bug fixes

  * Fix compile-time deps in Plug.Builder
  * Do not require routes to be compile-time binaries in `Plug.Router.forward/2`

## v1.13.4 (2022-03-10)

### Bug fixes

  * Improve deprecation warnings

## v1.13.3 (2022-02-12)

### Enhancements

  * [Plug.Builder] Introduce `:copy_opts_to_assign` instead of `builder_opts/0`
  * [Plug.Router] Do not introduce compile-time dependencies in `Plug.Router`

## v1.13.2 (2022-02-04)

### Bug fixes

  * [Plug.Router] Properly fix regression on Plug.Router helper function accidentally renamed

## v1.13.1 (2022-02-03)

### Bug fixes

  * [Plug.Router] Fix regression on Plug.Router helper function accidentally renamed

## v1.13.0 (2022-02-02)

### Enhancements

  * [Plug.Builder] Do not add compile-time deps to literal options in function plugs
  * [Plug.Parsers.MULTIPART] Allow custom conversion of multipart to parameters
  * [Plug.Router] Allow suffix matches in the router (such as `/feeds/:name.atom`)
  * [Plug.Session] Allow a list of `:rotating_options` for rotating session cookies
  * [Plug.Static] Allow a list of `:encodings` to be given for handling static assets
  * [Plug.Test] Raise an error when providing path not starting with "/"

### Bug fixes

  * [Plug.Upload] Normalize paths coming from environment variables

### Deprecations

  * [Plug.Router] Mixing prefix matches with globs is deprecated
  * [Plug.Parsers.MULTIPART] Deprecate `:include_unnamed_parts_at`

## v1.12.1 (2021-08-01)

### Bug fixes

  * [Plug] Make sure module plugs are compile time dependencies if init mode is compile-time

## v1.12.0 (2021-07-22)

### Enhancements

  * [Plug] Accept mime v2.0
  * [Plug] Accept telemetry v1.0
  * [Plug.Conn] Improve performance of UTF-8 validation
  * [Plug.Conn.Adapter] Add API for creating a connection
  * [Plug.Static] Allow MFA in `:from`

## v1.11.1 (2021-03-08)

### Enhancements

  * [Plug.Upload] Allow transfer of ownership in Plug.Upload

### Bug fixes

  * [Plug.Debugger] Drop CSP Header when showing error via Plug.Debugger
  * [Plug.Test] Populate `query_params` from `Plug.Test.conn/3`

## v1.11.0 (2020-10-29)

### Enhancements

  * [Plug.RewriteOn] Add a new public to handle `x-forwarded` headers
  * [Plug.Router] Add macro for `head` requests

### Bug fixes

  * [Plug.CSRFProtection] Do not crash if request body params are not available
  * [Plug.Conn.Query] Conform `www-url-encoded` parsing to whatwg spec

### Deprecations

  * [Plug.Parsers.MULTIPART] Deprecate passing MFA to MULTIPART in favor of a more composable approach

## v1.10.4 (2020-08-07)

### Bug fixes

  * [Plug.Conn] Automatically set secure when deleting cookies to fix compatibility with SameSite

## v1.10.3 (2020-06-10)

### Enhancements

  * [Plug.SSL] Allow host exclusion to be checked dynamically

### Bug fixes

  * [Plug.Router] Fix router telemetry event to follow Telemetry specification. This corrects the telemetry event added on v1.10.1.

## v1.10.2 (2020-06-06)

### Bug fixes

  * [Plug] Make `:telemetry` a required dependency
  * [Plug.Test] Populate `:query_string` when params are passed in

### Enhancements

  * [Plug] Add `Plug.run/3` for running multiple Plugs at runtime
  * [Plug] Add `Plug.forward/4` for forwarding between Plugs

## v1.10.1 (2020-05-15)

### Enhancements

  * [Plug.Conn] Add option to disable uft-8 validation on query strings
  * [Plug.Conn] Support `:same_site` option when writing cookies
  * [Plug.Router] Add router dispatch telemetry events
  * [Plug.SSL] Support `:x_forwarded_host` and `:x_forwarded_port` on `:rewrite_on`

### Bug fixes

  * [Plug.Test] Ensure parameters are converted to string keys

## v1.10.0 (2020-03-24)

### Enhancements

  * [Plug.BasicAuth] Add `Plug.BasicAuth`
  * [Plug.Conn] Add built-in support for signed and encrypted cookies
  * [Plug.Exception] Allow to use atoms as statuses in the `plug_status` field for exceptions

### Bug fixes

  * [Plug.Router] Handle malformed URI as bad requests

## v1.9.0 (2020-02-07)

### Bug fixes

  * [Plug.Conn.Cookies] Make `decode` split on `;` only, remove `$`-prefix condition
  * [Plug.CSRFProtection] Generate url safe CSRF masks
  * [Plug.Parsers] Treat invalid content-types as parsing errors unless `:pass` is given
  * [Plug.Parsers] Ensure parameters are merged when falling back to `:pass` clause
  * [Plug.Parsers] Use HTTP status code 414 when query string is too long
  * [Plug.SSL] Rewrite port when rewriting a request coming to a standard port

### Enhancements

  * [Plug] Make Plug fully compatible with new Elixir child specs
  * [Plug.Exception] Add actions to exceptions that implement `Plug.Exception` and render actions in `Plug.Debugger` error page
  * [Plug.Parsers] Add option to skip utf8 validation
  * [Plug.Parsers] Make multipart support MFA for `:length` limit
  * [Plug.Static] Accept MFA for `:header` option

### Notes
  * When implementing the `Plug.Exception` protocol, if the new `actions` function is not implemented, a warning will printed during compilation.

## v1.8.3 (2019-07-28)

### Bug fixes

  * [Plug.Builder] Ensure init_mode option is respected within the Plug.Builder DSL itself
  * [Plug.Session] Fix dropping session with custom max_age

## v1.8.2 (2019-06-01)

### Enhancements

  * [Plug.CSRFProtection] Increase entropy and ensure forwards compatibility with future URL-safe CSRF tokens

## v1.8.1 (2019-06-01)

### Enhancements

  * [Plug.CSRFProtection] Allow state to be dumped from the session and provide an API to validate both state and tokens
  * [Plug.Session.Store] Add `get/1` to retrieve the store from a module/atom
  * [Plug.Static] Support Nginx range requests
  * [Plug.Telemetry] Allow extra options in `Plug.Telemetry` metadata

## v1.8.0 (2019-03-31)

### Enhancements

  * [Plug.Conn] Add `get_session/1` for retrieving the whole session
  * [Plug.CSRFProtection] Add `Plug.CSRFProtection.load_state/2` and `Plug.CSRFProtection.dump_state/0` to allow tokens to be generated in other processes
  * [Plug.Parsers] Allow unnamed parts in multipart parser via `:include_unnamed_parts_at`
  * [Plug.Router] Wrap router dispatch in a connection checkpoint to avoid losing information attached to the connection in error cases
  * [Plug.Telemetry] Add `Plug.Telemetry` to facilitate with telemetry integration

### Bug fixes

  * [Plug.Conn.Status] Use IANA registered status code for HTTP 425
  * [Plug.RequestID] Reduce RequestID size by relying on base64 encoding
  * [Plug.Static] Ensure etags are quoted correctly
  * [Plug.Static] Ensure vary header is set in 304 response
  * [Plug.Static] Omit content-encoding header in 304 responses

## v1.7.2 (2019-02-09)

  * [Plug.Parser.MULTIPART] Support UTF-8 filename encoding in multipart parser
  * [Plug.Router] Add `builder_opts` support to `:dispatch` plug
  * [Plug.SSL] Do not disable client renegotiation
  * [Plug.Upload] Raise when we can't write to disk during upload

## v1.7.1 (2018-10-24)

  * [Plug.Adapters.Cowboy] Less verbose output when plug_cowboy is missing
  * [Plug.Adapters.Cowboy2] Less verbose output when plug_cowboy is missing

## v1.7.0 (2018-10-20)

### Enhancements

  * [Plug] Require Elixir v1.4+
  * [Plug.Session] Support MFAs for cookie session secrets
  * [Plug.Test] Add `put_peer_data`
  * [Plug.Adapters.Cowboy] Extract into [plug_cowboy][plug_cowboy]
  * [Plug.Adapters.Cowboy2] Extract into [plug_cowboy][plug_cowboy]

### Bug fixes

  * [Plug.SSL] Don't redirect excluded hosts on Plug.SSL

### Breaking Changes

  * [Plug] Applications may need to add `:plug_cowboy` to your deps to use this version

## v1.6

See [CHANGELOG in the v1.6 branch](https://github.com/elixir-plug/plug/blob/v1.6/CHANGELOG.md).

  [plug_cowboy]: https://github.com/elixir-plug/plug_cowboy
