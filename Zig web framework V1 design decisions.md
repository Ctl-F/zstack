# Zig web framework: V1 design decisions

Dec 16, 2026 · @Spencer

This document records the V1 decisions for a Zig full-stack web framework, with the reasoning behind each one.

## Scope and toolchain

The framework lets one developer write a full web application in Zig: the server, the page templates, and the client logic. The toolchain generates the JavaScript glue, so application code never includes hand-written JavaScript.

- Web is the first target. Mobile comes later, if the web model proves out.
- Zig is pinned to the latest 0.17.x patch release, recorded in `build.zig.zon` and in CI.
- Apps come first. Richer interactive content, such as canvas-based tools, follows once the core model is stable.

## Project layout

A project has three directories, each a separate Zig module. The project generator creates the layout and the `build.zig` that wires the modules together.

```
myproject/
  build.zig
  build.zig.zon
  engine/   generated host executable: registry, server, asset serving
  app/      server business logic; root.zig is the API surface
  shared/   wire types only: no logic, no I/O
  web/      client module, compiled to WebAssembly: pages and handlers
```

`app/internal/` holds server-only code that is never reachable from the client.

## Module boundaries

The build graph enforces the boundaries, so a violation fails to compile rather than relying on review.

- `engine` depends on `app`, `shared`, and the built client assets as artifacts. It never depends on `web` source.
- `app` depends on `shared` only.
- `web` depends on `shared` and the generated `api` stubs. It never imports `app`, so no server code reaches the WebAssembly build.
- Nothing depends on `engine`.
- `shared` contains data definitions only, so both sides can use the same types without sharing logic.

The generator is a build step. It reads the directories and emits the registry, the `api` stubs, and the page bundles. Generated files carry a header, and CI regenerates them and fails on any diff, so hand edits are caught.

## Routes

There is one route primitive. Pages and server functions are both routes, and they differ only in the response type they declare. A preset bundles the defaults for each common case, and any route can override a preset field.

- Each route is declared through an `Api` wrapper that takes a struct and builds the route table from its public functions at compile time.
- Each route declares its method in config. A route with no method is a build error.
- Paths are templates. `/clients/{id}` makes `id` a path parameter, and static segments take priority over placeholders.
- Route conventions are never inferred from function names. A name like `listClients` does not imply GET.
- The manifest lists every route with its resolved settings, and it’s committed to the repository, so API changes appear in review.
- Unknown config keys are build errors, so typos fail loudly.

## Parameters and results

Handlers take a context and, optionally, one input struct. Zig functions have no default parameters, so defaults live in the struct’s fields.

- `ctx` is always the first parameter. It carries the request, identity, data handle, I/O, and allocators.
- The input struct’s fields bind from the path when the name matches a placeholder. Otherwise they bind from the query on GET and from the body on other methods.
- A field with a default is optional. A missing or malformed required field returns 400 before the handler runs.
- Unknown query fields are ignored and remain readable through `ctx.request`.
- Return types carry the response kind: `api.Page(view)`, `api.Json(T)`, and `api.Fragment(view)`. A plain return type is a build error unless config sets its kind.
- Errors from an error set map to status codes. Unmapped errors return 500 without internal detail.

## Pages and fragments

A page is a route whose response is HTML and that renders a view. A fragment is a route that returns part of a page, and it is kept separate so the build can check how it is used.

- Views are written in `page.zig`, with their static structure in `page.zon`. Both are compiled on the server only.
- A view is referenced as `views.name`, so a missing view is a build error.
- A fragment declares the slot it fills, such as `.fills = views.viewClaim.persons`. The build checks that the slot exists and that the fragment’s root matches it.
- A fragment must not contain `html`, `head`, or `body`, and it must not contain inline script.
- Fragments are not requestable as top-level navigation. They respond only to same-origin `fetch`, XHR, and same-origin iframes, checked with Fetch Metadata headers, plus a custom header for older browsers.
- Fragment responses carry `Vary` headers so caches can’t mix them up.

## Client runtime

The WebAssembly module handles behavior: event handlers and DOM operations. It doesn’t contain the view code, and it never receives the data model.

- Pages are server-rendered. The browser gets finished HTML, and no model is shipped for hydration.
- Event handlers attach through document-level delegation, keyed by handler IDs in attributes. Inline JavaScript is never used, so a strict Content Security Policy works.
- Generated JavaScript bindings turn each DOM operation into a call into the WebAssembly module, so Zig code never touches JavaScript directly.
- Handlers work on a DOM transaction. A transaction owns one or more disjoint scopes, reads are cached, writes are recorded as operations, and `commit` applies them in one batch.
- A scope selects a subtree with a CSS-like selector. A range selector uses the `@` prefix, such as `@clients`, and matches the siblings between a start and an end comment marker. Ranges let a handler read two items out of a list of a hundred without touching the rest.
- Nodes carry stable keys, so moving a row between two scopes keeps its focus, input values, and listeners.
- Each node has a version. A commit that finds a node changed since it was read fails for that node, so a slow handler can’t overwrite a user’s new input.
- Handlers that await a server call are split into two transactions around the await.

## Server runtime

The server is designed for multiple instances from the start. Development usually runs one, but the design doesn’t assume it.

- One accept loop parses requests within configured limits. A bounded queue feeds a fixed worker pool, and a full queue returns 503.
- Each request gets its own arena, freed when the response is sent.
- Synchronous mode is a configuration setting that runs one worker through the same code path, for debugging and tests.
- Process-wide state is limited to immutable startup configuration and the route registry. There are no process-wide mutable registries.
- Instance-local caches may improve performance, but they are never a correctness dependency. The framework makes no guarantee that caches are shared across instances.
- Durable state lives in the database or in the session table. Writes use optimistic version checks, and non-GET requests accept idempotency keys.
- Per-instance rate limits come first. A shared-store interface is defined now, and global limits can be added later.
- Health checks separate liveness from readiness, and shutdown drains in-flight requests before exit.
- Every response carries the build ID, and logs carry instance and build IDs.

## Security V1

This is the first security design. It is not yet reviewed by a security professional, and it needs review before enterprise use.

- **Sessions** live in a database table. The cookie holds a random token, and the table stores only its hash. Each row records creation time, last seen time, absolute and idle expiry, revocation, and optionally IP and user agent.
- **Revocation** sets `revoked_at`. Logout, password change, and admin action all use it.
- **Rotation** issues a new token on login and on any change in privilege, which prevents session fixation.
- **Cookies** are `HttpOnly`, `Secure`, and `SameSite`, scoped to the narrowest path the app allows.
- **Passwords** are hashed with Argon2id, with tunable parameters.
- **Login** has rate limits per account and per source address, with lockout that doesn’t reveal whether an account exists.
- **Authentication runs before authorization.** Each route declares its permission, and the framework enforces it for every route.
- **Configuration** uses dedicated slots: `ingress`, `security`, `authorization`, and `telemetry`. Each slot takes a config struct for the built-in implementation or a custom implementation of its interface. The framework owns the internal order.
- **Every config field defaults to on.** Disabling a protection requires an explicit `false`.
- **Identity providers** such as OIDC are optional middleware added later, not part of V1.

## Open questions

- [ ] Should a custom security implementation replace the whole security slot, or only the credential check? The current lean is the credential check, so custom code can’t skip session rules.
- [ ] Should the authorization slot allow a custom implementation at all, given that enforcement stays with the framework?
- [ ] Should the generated manifest be committed and diffed in CI, as proposed, or only produced at build time?
- [ ] Should a streaming response mode be part of V1? It helps slow queries but complicates fragments and ranges, so the current lean is no.
- [ ] Which standard library HTTP and I/O APIs does Zig 0.17 provide for the accept loop and worker pool? These need checking before the server runtime is built.
