# rate-limiter

This middleware prevents one organization from admitting unlimited requests to
application handlers. Every business request must pass an organization-wide quota
and an organization + HTTP method + endpoint quota. Writes have stricter defaults
than reads. Limiter state is entirely in memory.

The motivating scenario was one client's sync consuming 40% of API capacity for
three hours and affecting other clients. The design aims to bound that client's
admitted work while preserving service for other organizations. Request quotas
alone do not establish a CPU or database capacity share; that needs the incident
validation described below.

**Stack:** Java 17, Gradle 8.7 wrapper, JDK HTTP server/Filter, JUnit Jupiter 5.10.2.
The application has no third-party runtime dependencies, database, or external cache.

## Included deliverables

| Deliverable | Source |
| --- | --- |
| Middleware registered before business handlers | [RateLimitFilter.java](src/main/java/com/ratelimiter/RateLimitFilter.java) |
| Atomic in-memory quota engine | [InMemoryRateLimiter.java](src/main/java/com/ratelimiter/InMemoryRateLimiter.java) |
| Configuration loader and validation | [AppConfig.java](src/main/java/com/ratelimiter/AppConfig.java) |
| Standard/premium policies and org overrides | [Default configuration](config/rate-limiter.properties), [small demo configuration](config/demo.properties) |
| Minimal integration and sample routes | [DemoServer.java](src/main/java/com/ratelimiter/DemoServer.java), [Endpoint.java](src/main/java/com/ratelimiter/Endpoint.java), [Main.java](src/main/java/com/ratelimiter/Main.java) |
| Live HTTP demonstration | [Executable curl scenario](scripts/demo.sh) |
| Automated checks | [17 JUnit tests](src/test/java/com/ratelimiter/RateLimiterTests.java) |
| Design, commands, limitations and AI iteration | This README, [code walkthrough](docs/CODE_WALKTHROUGH.md), and [AI_USAGE.md](AI_USAGE.md) |

## Build and run

Open a terminal in the `rate-limiter` directory and run:

```sh
./gradlew clean build
./gradlew run --args='config/demo.properties'
```

Requires **JDK 17** (`java` and `javac`) and a POSIX shell for these examples.
Use `gradlew.bat` for the Gradle commands on Windows. The wrapper pins Gradle 8.7;
no global Gradle or Maven installation is required. The first build needs network
access for any uncached Gradle/JUnit artifacts. Cached builds can use `--offline`.

The server runs at **http://127.0.0.1:8080**. Ctrl-C stops it. Change `server.port`
if that port is occupied. The demo config uses a 10-second window and small quotas.
For the requested 100/500-request policies, run:

```sh
./gradlew run --args='config/rate-limiter.properties'
```

Other commands:

```sh
./gradlew test       # JUnit checks, including real loopback HTTP requests
./gradlew build      # compile, test, JAR and application distributions
./gradlew run        # defaults to config/rate-limiter.properties
```

The optional `build.sh`, `test.sh` and `run.sh [config-file]` scripts delegate to
Gradle. Test reports are generated under `build/reports/tests/test/index.html` and
`build/test-results/test/`; distribution ZIP/TAR files are under `build/distributions/`.
Those generated application distributions differ from the source submission ZIP:
the source ZIP includes the tests, wrapper, documentation and Java sources.

## Sample routes and a quick demonstration

Demo identity is an allowlisted `X-API-Key` mapped to an org and policy on the
server. `demo-standard` belongs to acme; `demo-premium` belongs to globex. These
public demo keys are not production credentials. `X-Org-Id` and `X-Tier` headers
cannot choose an identity or upgrade a policy.

| Method | Route | Quota category | Admitted response |
| --- | --- | --- | --- |
| GET, HEAD | `/health` | Public and unmetered | 200 |
| GET, HEAD | `/items` | Read | 200 |
| GET, HEAD | `/items/{id}` | Read | 200 |
| POST | `/items` | Write | 201 |
| PUT, PATCH, DELETE | `/items/{id}` | Write | 200 |

The routes return success metadata; they demonstrate middleware integration and
do not implement persistent CRUD. Each business method/template pair has its own
per-org bucket. GET and HEAD have separate method keys with the same read default.
Individual IDs and query strings never create new buckets.

With `config/demo.properties`, standard has **5 total requests**, **5 per read
endpoint**, and **2 per write endpoint** per 10-second window. Premium has 10/10/4.

For the live demo, we use a POSIX shell script around `curl` so the terminal
shows real responses and checks each result. Pasted commands alone leave result
checking manual; a Python or `jq` driver adds a dependency without improving this
fixed sequence. Server startup remains explicit in a separate terminal so the
recording shows both the running application and the client requests.

Start a fresh server with `./gradlew run --args='config/demo.properties'`. After
its `Listening` message, run the executable [curl demo](scripts/demo.sh) promptly
in a second terminal with `curl` installed:

```sh
./scripts/demo.sh
# Optional: point at the same demo configuration on a different host/port.
./scripts/demo.sh http://127.0.0.1:18080
```

The script prints the commands, response headers/bodies, and a PASS for each
expected result. It checks `201 → 201 → 429` for standard writes, then
`200 → 200 → 200 → 429` for standard reads, plus successful premium GET and PUT
requests. The 429 checks verify the exhausted scope and a positive `Retry-After`.
A failed request or assertion exits nonzero. The initial health check consumes no
quota. Run only one invocation per fresh window, without other traffic using the
demo keys; the two example invocations above are alternatives.

For a recording, begin capture before starting the server, run the script as soon
as it is ready, then explain the captured output after the sequence finishes.
The same requests are shown below for manual use. Use either the script or the
manual block on a fresh server; running both back-to-back consumes the same quota.
Execute the manual block promptly after starting the server:

```sh
# First two writes return 201; the third returns endpoint 429 + Retry-After.
for i in 1 2 3; do
  curl -i -X POST -H 'X-API-Key: demo-standard' http://127.0.0.1:8080/items
done

# Three reads still pass: the rejected write did not consume org quota.
# The fourth read returns org 429, because the org has admitted five calls total.
for i in 1 2 3 4; do
  curl -i -H 'X-API-Key: demo-standard' http://127.0.0.1:8080/items
done

# Another org remains independent.
curl -i -H 'X-API-Key: demo-premium' http://127.0.0.1:8080/items

# Example item route; counts against the premium org and its PUT-template bucket.
curl -i -X PUT -H 'X-API-Key: demo-premium' http://127.0.0.1:8080/items/123
```

If the demonstration crosses a window boundary, counts reset. Restart and repeat
promptly, or rely on the deterministic tests, which advance an injected clock and
do not sleep. For longer demos, adjust `window.seconds` and restart.

## Configuration schema

Configuration is an external UTF-8 Java properties file, read once at startup.
Edit the file and restart to change limits; no Java edit or recompile is required.
All quotas use the same `window.seconds`. There is no hot reload.

| Key | Default / required | Meaning and validation |
| --- | --- | --- |
| `server.host` | `127.0.0.1` | Nonblank bind address. Default is loopback. |
| `server.port` | `8080` | Integer 0–65535; 0 requests an ephemeral port. |
| `server.threads` | `8` | Worker threads, 1–64. |
| `window.seconds` | `60` | Common fixed window, 1–3600 seconds. |
| `max.active.orgs` | `1000` | Maximum orgs tracked per window, 1–100000. |
| `policy.<name>.total` | Required for each policy | Organization-wide admitted-request quota. |
| `policy.<name>.read` | Required for each policy | Quota for each org + read method/template. |
| `policy.<name>.write` | Required for each policy | Quota for each org + write method/template. |
| `org.<id>.policy` | Required for each org | Name of an existing policy. |
| `org.<id>.api-key` | Required for each org | Nonblank demo key, uniquely assigned to one org. |
| `org.<id>.total` | Inherits policy | Optional organization-specific total override. |
| `org.<id>.read` | Inherits policy | Optional organization-specific read override. |
| `org.<id>.write` | Inherits policy | Optional organization-specific write override. |

All quota values must be integers from 1 to 1000000. The effective write quota
must be strictly lower than the effective read quota. Org IDs are 1–64 letters,
digits, underscores or hyphens. At least one org/key is required. Unknown keys,
missing policy references, duplicate API-key assignments and invalid effective
policies fail startup. Policy/org overrides do not introduce separate window sizes.

Complete default file:

```properties
# Demo keys are public examples, not production credentials.
server.host=127.0.0.1
server.port=8080
server.threads=8
window.seconds=60
max.active.orgs=1000

policy.standard.total=100
policy.standard.read=100
policy.standard.write=20
policy.premium.total=500
policy.premium.read=500
policy.premium.write=100

org.acme.policy=standard
org.acme.api-key=demo-standard
org.globex.policy=premium
org.globex.api-key=demo-premium
# Example per-organization override, independent of other standard clients.
org.custom.policy=standard
org.custom.api-key=demo-custom
org.custom.total=150
```

`custom` demonstrates a 150-request total without changing other standard orgs.
Its per-endpoint limits still inherit read=100 and write=20. Endpoint quotas apply
per organization; they are not global pools shared by different clients. Separate
write routes have separate counters, with the org-wide total limiting their sum.

### How demo.properties is used

The [annotated demo configuration](config/demo.properties) explains every setting
beside its value. Select it explicitly with
`./gradlew run --args='config/demo.properties'`; `Main` passes that path to
`AppConfig.load`. The loader reads this file once, validates it, and constructs
the server configuration, policies, and API-key lookup. It loads this file on its
own; it does not merge it with `config/rate-limiter.properties`. A plain
`./gradlew run` selects `config/rate-limiter.properties` instead.

| Properties | Consumer | Use in the demo |
| --- | --- | --- |
| `server.host`, `server.port`, `server.threads` | `DemoServer` | Bind to `127.0.0.1:8080` with eight workers sharing one limiter. |
| `window.seconds`, `max.active.orgs` | `InMemoryRateLimiter`; the filter also uses the window in 429 details | Use common 10-second quota windows and track at most 1000 organizations per window. |
| `policy.standard.*`, `policy.premium.*` | `AppConfig` creates `Policy` values | Set standard total/read/write limits to 5/5/2 and premium to 10/10/4. Read/write limits apply to each method/template; the total spans them all. |
| `org.<id>.policy`, `org.<id>.api-key` | `AppConfig` creates the client lookup; `RateLimitFilter` resolves each request | Map `X-API-Key: demo-standard` to acme/standard and `demo-premium` to globex/premium, with independent organization counters. |

These values produce the [curl scenario](scripts/demo.sh): acme gets two
successful writes, an endpoint 429, three successful reads, then an org 429;
globex's requests still pass. Restart after changing properties. If you change
quotas, update the script's expected responses; if you change the port, pass its
matching base URL to the script.

## Algorithm decision: why fixed windows here?

Fixed windows were the starting point in the retained implementation record.
There is no recorded pre-implementation comparison or benchmark of token bucket
and sliding window. The assessment below makes the current reason for retaining
that choice explicit; it is not a claim that those experiments happened earlier.

We retain fixed windows for this PoC because the immediate goal is to cap a
backlogged sync tenant's admissions per configured interval while keeping the
joint organization/endpoint decision easy to inspect and verify. Token bucket
loses for this scope because its independent burst capacity and refill rate need
a burst policy that has not been specified; substituting it would change the
quota contract. Exact sliding window loses because a ceiling over every rolling
interval has not been required for this PoC, so retaining and expiring admission
timestamps for both scopes adds state management without a demonstrated need.
Fixed windows accept reset-boundary bursts; if the incident replay shows those
bursts harm other tenants, that evidence overrides this simplicity preference.

| Candidate | Benefit for the sync workload | Reason to retain or set aside for this PoC |
| --- | --- | --- |
| Fixed window — selected | Bounds sustained admissions with counters for one interval; the two quotas and reset behavior are easy to inspect and test. | Matches the selected interval-count contract with small state and timing logic. Accepts nearly two intervals' allowance around a boundary, so it cannot promise smooth load or protection over every rolling minute. |
| Token bucket | A refill rate can constrain sustained sync traffic while a separate bucket capacity controls bursts. It also supports constant state per quota. | Requires specifying both refill rate and burst capacity, changing the current interval-reset contract and retry calculation. With capacity 100 and refill 100/minute, an initially full bucket can admit almost 200 requests in the first minute. Set aside here because no independent burst allowance was specified, not because it needs a database or is inherently too expensive. |
| Sliding window | An exact rolling window can enforce at most 100 admissions in any 60 seconds, removing the fixed-boundary double allowance. | An exact event log retains and expires admitted timestamps for both scopes; a weighted two-counter approximation uses less state but does not provide that exact guarantee. Both change the current semantics. Set aside because a rolling ceiling was not part of the selected PoC contract; it would be preferable if incident validation shows boundary bursts violate service budgets. |

This is a scope and semantics choice, not a measured performance win. All three
can run in memory and must preserve the same joint check-and-consume invariant.
If the replay shows reset bursts or synchronized retries harm other tenants,
revisit token bucket with an explicit burst budget or an exact sliding window.
If expensive requests exhaust CPU/DB capacity even within quota, add cost or
concurrency controls; changing the time-window algorithm alone will not fix that.

## Minimal integration example

The complete runnable integration is [DemoServer.java](src/main/java/com/ratelimiter/DemoServer.java).
It creates a root HTTP context, installs the filter once, and keeps quota logic
out of its handler. These are the registration lines inside that constructor:

```java
var limiter = new InMemoryRateLimiter(
        config.windowSeconds(), config.maxActiveOrgs(), clock);
context.getFilters().add(new RateLimitFilter(config, limiter));
```

For a small application using that integration:

```java
import com.ratelimiter.AppConfig;
import com.ratelimiter.DemoServer;
import java.nio.file.Path;

public final class MinimalIntegration {
    public static void main(String[] args) throws Exception {
        AppConfig config = AppConfig.load(Path.of("config/demo.properties"));
        DemoServer server = new DemoServer(config, System::nanoTime);
        Runtime.getRuntime().addShutdownHook(new Thread(server::close));
        server.start();
        System.out.println("Listening on port " + server.port());
    }
}
```

The supplied [Main.java](src/main/java/com/ratelimiter/Main.java) already
provides this entry point with a configurable file argument. Existing routes are
declared centrally in [Endpoint.java](src/main/java/com/ratelimiter/Endpoint.java).
To add another application route, extend that registry/resolver and its handler;
do not add rate-limiter calls to each route.

### Request sequence and lock scope

This sequence shows a valid business request. Public health checks and
authentication/routing errors return from the filter before calling the limiter.

```mermaid
sequenceDiagram
    participant C as Client
    participant F as RateLimitFilter
    participant L as InMemoryRateLimiter
    participant H as Business handler

    C->>F: Business request
    F->>F: Resolve demo identity and canonical route
    F->>L: acquire(client, endpoint)
    rect rgb(235, 240, 245)
        Note over L: Acquire instance monitor (synchronized)
        L->>L: Sample monotonic clock and expire old window
        L->>L: Check capacity, then both quotas if available
        alt Capacity available and both quotas pass
            L->>L: Increment both counters and create ALLOWED decision
        else Quota or state capacity exhausted
            L->>L: Consume neither quota and create denial decision
        end
        Note over L: Release monitor on method exit
    end
    L-->>F: Immutable Decision (monitor released)
    alt Allowed
        F->>H: chain.doFilter(exchange)
        H-->>C: Serialize and write 200/201 response
    else Denied
        F->>F: Set Retry-After and serialize error details
        F-->>C: Write 429 (quota) or 503 (capacity), skip handler
    end
```

The shaded region is the lock held by `InMemoryRateLimiter.acquire`. Concurrent
calls on that limiter wait for the same monitor, so no caller can interleave
between the quota checks and the two increments. Business handling, response
serialization, and socket writes all happen after the monitor is released.

## Quota semantics and error responses

The limiter uses fixed windows anchored to process start, not calendar minutes or
the rolling last minute. One short synchronized section reads a monotonic clock,
expires old state, checks both quotas, then increments both or neither. The clock
is sampled inside the lock; queued callers cannot apply a stale window decision.
The lock is released before response serialization or business-handler execution.

An admitted request consumes both quotas even if the handler later fails. A
rate-denied request consumes neither. Retries are new requests; there is no refund.
Independent concurrent counters would not make the two-quota operation atomic.

Example endpoint denial under the small demo configuration:

```http
HTTP/1.1 429 Too Many Requests
Content-Type: application/json; charset=utf-8
Cache-Control: no-store
Retry-After: 7
X-RateLimit-Violations: endpoint

{"error":"rate_limit_exceeded","violations":[{"scope":"endpoint","limit":2,"windowSeconds":10,"endpoint":"POST /items"}],"retryAfterSeconds":7}
```

The actual retry value is the positive whole-second ceiling of time until the next
window. If both quotas are exhausted, both violations are returned. Retry-After
gives the earliest retry time, not a reservation of capacity in the next window.
HEAD responses have no body; the scope header still identifies exhausted limits.

Other responses:

| Status | Meaning |
| --- | --- |
| 401 | Missing, invalid or ambiguous demo key; no business quota consumed. |
| 404 | Authenticated request to an unsupported route; no business quota consumed. |
| 405 + `Allow` | Authenticated request using an unsupported method for a known route. |
| 503 + `Retry-After` | `max.active.orgs` reached for a new org. Error: `rate_limiter_capacity_exceeded`. |

State capacity is different from an exceeded org quota, so it returns 503 rather
than a misleading 429. Existing active orgs retain their counters. Expired state is
cleared at the next window; active entries are never evicted to grant fresh quota.
All error responses use JSON and `Cache-Control: no-store`, with bodyless HEAD
responses as required by HTTP semantics.

## Verification

Validated December 22, 2026 with Java 17.0.12 and Gradle 8.7:

* `./gradlew --no-daemon clean build` succeeded: **17 tests, 0 failures, 0 errors,
  0 skipped**; Java compilation uses `-Xlint:all -Werror`.
* Tests cover quota boundaries, org isolation, premium/org overrides, shared totals
  across routes, denial without partial charging, both exhausted scopes, exact
  window reset and retry rounding, state-capacity behavior and config validation.
* Concurrency scenarios coordinate 200 callers with latches, verifying the exact
  admitted count and preserved quota. Injected-clock tests avoid time-based sleeps.
* Real loopback HTTP tests verify middleware placement, handler bypass, route
  normalization, identity/tier spoofing, 429/Retry-After, HEAD, 401, 404/405 and 503.
* A Gradle launch/HTTP smoke check verified health 200, missing-key 401, writes
  201/201/429, positive Retry-After, valid JSON and an unaffected premium org.

The live curl demo was also verified on December 29, 2026 against a temporary
loopback server using the demo configuration: standard writes **201/201/429**,
standard reads **200/200/200/429**, and premium GET/PUT **200/200**. Both 429s had
the expected scope and positive `Retry-After`. A repeated run with exhausted
quota and a run against the stopped server both exited nonzero. Shell syntax
checking (`sh -n scripts/demo.sh`) passed. Both quota-denial paths were observed
through the running middleware.

JUnit assertions fail the build; Gradle produces an HTML/XML report. HTTP checks
require permission to bind ephemeral loopback ports. Generated reports are not
included in the source ZIP and are recreated by `./gradlew test`.

### Planned validation against the three-hour sync incident

**Status:** the checks above establish admission correctness. No production
incident trace, three-hour load replay, or production capacity measurement has
been run for this submission. The demo handlers return metadata without real
database work, so their throughput cannot establish that the incident is solved.
The following is the validation plan before accepting the design for that use.

1. **Define the workload and budgets.** Obtain a sanitized trace with relative
   timestamps, anonymous organization IDs, method/route, concurrency, retries,
   and endpoint cost/latency where available. Preserve the noisy tenant's mix
   and timing alongside normal tenants, including standard, premium, and custom
   policies. If no trace is available, use a reproducible synthetic workload with
   a recorded seed, arrival rates, read/write mix, concurrency, and retry policy.
   Calibrate that mix against a representative service: 40% of API capacity does
   not imply 40% of request count. Until calibrated, label it a sync approximation.
2. **Check the entire duration deterministically.** Drive the limiter with an
   injected clock through 180 complete 60-second windows, including mixed routes,
   a constantly backlogged sync organization, and normal traffic below quota.
   Assert both ceilings in every window, no partial charging on denial, positive
   retry delays, and independent quotas for other organizations. For an aligned
   three-hour interval under the default standard policy, admissions cannot
   exceed 18,000 total or 3,600 for any one write method/template. These counts
   include admitted retries. For a replay that starts between boundaries, count
   each intersected window instead of assuming exactly 180. This proposed
   simulation checks long-duration quota accounting quickly; it cannot measure
   real latency or resource saturation.
3. **Replay at real time against representative handler costs.** In an isolated
   environment, run 15 minutes of normal traffic, three hours with the sync
   traffic added, then 15 minutes of recovery. Compare a normal-traffic baseline,
   a sync run with admission disabled in the harness, and the same sync run with
   the limiter enabled, using the same resources, workload, and starting data.
   Generate arrivals independently of response completion so a slow service
   cannot silently reduce the offered load. Record generator lag and dropped
   attempts; repeat runs to distinguish a consistent result from noise.
4. **Exercise the failure shapes as well as steady traffic.** Concentrate a full
   allowance immediately before and after a reset; test many clients retrying
   together at `Retry-After`, clients adding jitter, and clients ignoring it.
   Include mixed expensive writes, an idle sync resuming in a burst, and traffic
   that moves between routes but remains subject to the organization total.
   Use separate restart and multi-replica runs to expose the documented loss of
   quota continuity; the current design is not expected to pass a global quota
   requirement across those events.

Collect offered, admitted, denied, completed, and failed requests by organization
and route in the test harness; separate 429 from 503 and downstream errors. Measure
other tenants' p50/p95/p99 end-to-end latency, throughput and timeouts, handler
invocations after denial, CPU, heap/GC, decision latency/lock contention, worker
queue depth, and database utilization/waits. Track sync backlog, retry volume,
completed logical work, and completion time so a lower admission rate cannot hide
a sync that never catches up. Retrying a write is not proof of exactly-once work;
use the real application's idempotency behavior in the representative harness.

Pass/fail criteria must be recorded before running:

| Question | Acceptance criterion |
| --- | --- |
| Are both quotas correct for the full sync? | Zero organization or endpoint quota overruns in any aligned window; zero business-handler calls for requests denied by the filter. Validate the boundary-burst case separately from aligned-window counts. |
| Do other tenants remain usable? | Under-quota tenants receive no quota denials caused by the sync tenant. Their latency, successful throughput, and non-429 error rate meet agreed service budgets. Proposed starting gates are p99 latency within 10% of the normal-traffic baseline, at least 99% of its successful throughput for the same offered workload, and non-429 errors/timeouts at or below 0.1%; these are validation proposals, not supplied SLOs or achieved results. |
| Is the service stable for three hours? | CPU, DB waits, queue depth, and heap stay within recorded operational budgets, without a growing queue or retained-state trend after warm-up. Set numerical resource ceilings from the representative environment before the run. |
| Is the sync still operationally useful? | Completed logical work and backlog meet an agreed sync deadline. Compare required work with quota capacity first: more than 18,000 required admissions exceed one default standard organization's capacity for 180 aligned windows, even before accounting for other calls or retries. |

Retain the workload/seed, configuration, revision, resource limits, per-window
counts, time-series measurements, and pass/fail report. If boundary or retry
bursts break the budgets, compare smoother admission under the same workload and
long-run allowance with an explicit burst/rolling-window contract. If in-quota
work is still too costly, assess cost/concurrency limits. Until those checks pass,
this PoC demonstrates quota enforcement, not resolution of the capacity incident.

### Post-deployment confirmation of the incident fix

The primary outcome metric is **p99 successful business-request latency for
non-sync tenants during a sync**, compared with a baseline matched for route mix
and offered load. Watch five-minute windows throughout the first representative
three-hour sync after a canary rollout, then subsequent syncs. Use the same
measurement point and fixed tenant cohort before and after deployment. This is a
proposed production check; instrumentation and rollout remain unimplemented here.

Use the proposed replay budgets as provisional rollout gates: p99 at most 1.10
times baseline, at least 99% of baseline successful throughput at the same offered
load, and non-429 errors/timeouts at or below 0.1% for the non-sync cohort. Agree
the final service budgets before rollout. Track offered traffic and require no
sync-induced quota denials for below-quota non-sync tenants, so rejecting their
requests cannot masquerade as a latency improvement.
Pause expansion and investigate if a budget is breached in two consecutive
five-minute windows; severe service-budget violations trigger immediate rollback
or traffic containment under the service's incident procedure. Removing the
limiter can restore the original overload, so retain upstream sync throttling
when rolling back.

Correlate the outcome with the sync tenant's attributed CPU/DB work, overall
resource saturation, and its backlog/completion time. The original 40% capacity
claim needs resource attribution; request-count share cannot establish it.
Treat 429 counts as evidence that admission is active, and use other tenants'
latency, throughput, and errors to judge whether the incident pattern is resolved.
Use bounded sync/non-sync cohorts and canonical routes for metric labels; use
logs or sampled traces to investigate individual tenants. Keep the baseline,
rollout revision, dashboards, and complete sync observation window with the
incident follow-up, including any failed gates and the resulting action.

## Known limitations and the infrastructure migration

Production work is ranked below for a customer-facing API with multiple
replicas, routine deploys/restarts, and the motivating bulk-sync workload. The
order reflects what would block that deployment first. Re-rank for a different
topology or when load evidence exposes an earlier bottleneck; the lower-ranked
items still need explicit validation before general rollout.

| Priority | Constraint and production impact | Required next step |
| --- | --- | --- |
| 1 — trusted entry | Public demo keys are the identity boundary, and this server has no TLS. Organization quotas require a trustworthy tenant identity. | Integrate production authentication and server-selected tenant/policy context, terminate TLS at the approved ingress, and verify that clients cannot choose another tenant or tier before accepting customer traffic. |
| 2 — global correctness | Replica-local state multiplies allowances by replica count. Restarting any instance resets its counters and window origin, granting fresh quota during routine deploys or failures. | Move the joint check-and-consume to shared atomic state or a central limiter with defined expiry and failure behavior. Verify quotas across replicas, restarts, and store outages before treating them as fleet-wide guarantees. |
| 3 — incident outcome | Equal counts can hide expensive CPU/DB work or excessive concurrency. The demo has no production telemetry proving that other tenants stay usable during the three-hour sync. | Instrument the outcome metric above, calibrate quotas against representative costs, and pass the incident replay before general rollout. Add cost or concurrency controls if in-quota work still overloads the service; validate the outcome during the canary. |
| 4 — limiter capacity | State is capped and all decisions share one monitor. An undersized org cap produces 503s; contention and worker queues can become a new bottleneck. | Size for peak active organizations and measure decision latency, lock contention, heap/GC, queue depth, and capacity denials at the expected load. Preserve active quotas when handling capacity pressure. |
| 5 — unmetered ingress work | Health, invalid/denied requests, parsing, and slow connections consume resources before or outside business quotas. | Validate edge request/concurrency limits, timeouts, and backpressure against rejection floods and slow clients. Promote this work if ingress saturates before admitted business work does. |
| 6 — burst smoothing | Fixed-window boundaries permit nearly two windows' allowance close together; synchronized retries can amplify the burst. | Retain this behavior only if boundary/retry tests meet the service budgets. Promote smoothing work if they fail, then choose token bucket with an explicit burst budget or an exact sliding-window contract. |

The demo uses a fixed worker pool, bounded 128-task queue, caller-runs backpressure,
socket backlog 64, and eight finite method/template keys per organization. Expired
state is cleared under the monitor; active entries are never evicted to grant
fresh quota. These bounds need the capacity checks in priority 4.

With shared infrastructure, move **the joint check-and-consume** to one atomic
operation in a central limiter or shared store, with bounded TTL and consistent
server-side time/window rules. Redis scripting is one option; related keys must
be co-located for clustered atomic scripts. Two independent increments repeat the
partial-charge bug. Explicitly choose fail-open or fail-closed on store timeouts,
test multiple replicas and observe denial rates, decision latency, state size and
service saturation without unbounded per-tenant metric labels.

## AI usage and engineering gates

AI assisted with the plan, implementation, tests and documentation. The retained
design choices were fixed windows, joint quota admission, normalized bounded keys,
external configuration and explicit failure modes. Edwin redirected a real tooling
assumption: the assistant initially chose shell-only builds after checking Maven;
Edwin pointed out that Gradle was installed and used in Artikulon. The build was
then converted to the existing Gradle 8.7/JUnit setup, and its tests and launch were
verified. See [AI_USAGE.md](AI_USAGE.md) for the actual sequence and attribution
of user direction versus assistant output. The
[required on-camera walkthrough beat](docs/CODE_WALKTHROUGH.md#2-required-ai-pushback-example)
narrates the same Gradle correction. No timed challenge completion is claimed by
these build results.

Before implementing a new design or changing this one, write one decision
paragraph in this README naming the chosen approach, two or three alternatives,
and the specific reason each alternative loses for the problem's requirements
and constraints. State the accepted trade-off and what evidence would change the
choice. Review that paragraph before coding, even when choosing the simplest
option, and update it if the requirements change.

When correctness depends on ordering, sketch a small diagram beside the
responsible code before changing it. Mark lock acquisition and release, the
checks and state updates that must stay atomic, and when side effects such as
response serialization and writes occur. Review the diagram with the code and
update both together. Here, the diagram beside `InMemoryRateLimiter.acquire`
shows the local invariant, and the [request sequence](#request-sequence-and-lock-scope)
shows its interaction with the filter and handler.

For an incident-driven fix, name the post-deployment outcome metric, affected
cohort, baseline, observation window, success budget, and response to regression
before rollout. Rank open constraints by which blocks production first under
explicit deployment assumptions, and give each a next action. Revisit that order
when measurements or the deployment model change.

For AI-assisted work, record user constraints, assistant-generated decisions,
explicit corrections, the scope of any human review, and executed verification
separately. Identify missing history rather than inferring review from retained
code. Give every mandatory AI pushback question a required spoken slot in the
walkthrough with the actual proposal, correction, resulting change, and benefit.

For a team using coding agents, require compile/deterministic tests, independent
design/diff review, HTTP verification and a human merge decision. AI review is a
source of findings, not proof. Track accepted changes, rework/retries, review rounds,
flakiness, cycle time, escaped defects and model cost. If agent activity increases
while accepted work stalls, narrow the task/context, stop fan-out, inspect repeated
failures and repair the shared workflow before expanding it. These are proposed
team practices, not claimed historical measurements.

## Submission

Submit the provided **source ZIP** for the file option. Its top-level
`rate-limiter/` directory contains the middleware, configuration,
integration example, sample routes, tests, wrapper and documentation needed to
rebuild it. Extract before running the commands above.

References: [JDK Filter middleware](https://docs.oracle.com/en/java/javase/17/docs/api/jdk.httpserver/com/sun/net/httpserver/Filter.html),
[HTTP 429](https://www.rfc-editor.org/rfc/rfc6585.html#section-4).
