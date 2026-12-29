# Code walkthrough

Start with the design decision, give the required spoken AI pushback answer in
section 2, then follow one request through the implementation and connect the
tests to the motivating workload.

## 1. Decision and incident hypothesis

The scenario is one client's sync consuming 40% of API capacity for three hours
and affecting other clients. The hypothesis is that bounding its admitted work,
including stricter per-endpoint write quotas, preserves service for other tenants.
Equal request counts do not imply equal resource cost, so quota correctness alone
cannot confirm that hypothesis.

Fixed windows are the first algorithm in the retained record. There is no
recorded earlier token-bucket or sliding-window experiment. The
[README algorithm decision](../README.md#algorithm-decision-why-fixed-windows-here)
documents the current comparison: fixed windows match an explicit interval-count
contract with simple bounded counters; token bucket adds an independent burst and
refill contract; exact sliding window adds a rolling-interval guarantee and event
expiry state. A weighted counter approximation trades precision for less state.
All can be implemented in memory and all need atomic admission across both quotas.

Retaining fixed windows accepts boundary bursts as a PoC assumption. Explain this
before opening the engine: if reset bursts hurt other tenants, the choice needs
revisiting. No comparative performance result is claimed.

## 2. Required AI pushback example

**Required spoken beat, about 20–30 seconds.** Open
[build.gradle.kts](../build.gradle.kts) and explain the actual correction documented
in [AI_USAGE.md](../AI_USAGE.md#specific-user-redirection). Suggested narration,
to deliver in your own words:

> The assistant checked for Maven and settled on a shell-only build. I pushed
> back because Artikulon already used Gradle and asked it to use the existing
> tooling. It then inspected that setup and converted the project to a Gradle
> 8.7 wrapper with JUnit, giving us repeatable build commands and standard test
> reports.

Point to the application/test setup in `build.gradle.kts` and the pinned version
in [gradle-wrapper.properties](../gradle/wrapper/gradle-wrapper.properties).
Cover what the assistant proposed, what you challenged, what changed, and why
that change suited the team's tooling. Keep this spoken answer in the recording
when shortening other sections. The quota algorithm stayed the same during the
build conversion.

Also credit the assistant for generating the quota implementation and Javadoc.
The detailed locking rationale, inline explanations, and exception documentation
are assistant output retained in the submission. The
[direction and authorship record](../AI_USAGE.md#who-directed-and-generated-each-part)
distinguishes the known user instructions from gaps in the early prompt/review
history. Describe specific human code review only to the extent it was actually
performed; the log does not establish a line-by-line review of those comments.

## 3. Follow the request

The application types, nested types, constructors, methods, and all 17 test
scenarios contain Javadoc. Inline comments explain the admission and integration
decisions. Follow this order through `src/main/java/com/ratelimiter/`:

1. `Main`: configuration loading, monotonic time, and shutdown ownership.
2. `AppConfig`, `Policy`, `Client`: validation, inheritance, overrides, and trusted identity.
3. `DemoServer`: bounded workers and one filter installed before business handling.
4. `RateLimitFilter`, `Endpoint`: health, authentication, canonical routes, and HTTP errors.
5. `InMemoryRateLimiter`: fixed windows, bounded state, atomic admission, and retry rounding.
6. `JsonResponse`: escaping, UTF-8 byte lengths, HEAD, and exchange cleanup.
7. `src/test/java/com/ratelimiter/RateLimiterTests.java`: engine invariants,
   coordinated workers, configuration validation, and real HTTP exchanges.

The central invariant is that both quotas pass and both counters increment, or
neither counter increments. The engine lock is released before business handling.
The [request sequence diagram](../README.md#request-sequence-and-lock-scope) shows
the monitor boundary and both response paths, including serialization after unlock.
The concurrency helper submits 200 attempts to 16 workers and releases the first
worker wave through a shared gate. Clock-based scenarios advance injected time
without sleeps; HTTP scenarios use real ephemeral loopback ports.

Run the checks and generate the public API documentation:

```sh
./gradlew clean build javadoc
```

Generated Javadoc is at `build/docs/javadoc/index.html`. The source test Javadoc
explains each scenario; the test report is at `build/reports/tests/test/index.html`.

## 4. Run the curl scenario live

Start screen recording before launching the server. In terminal one, from the
project root, start a fresh demo instance:

```sh
./gradlew run --args='config/demo.properties'
```

As soon as the server prints `Listening`, run the
[curl demo](../scripts/demo.sh) in terminal two from the project root:

```sh
./scripts/demo.sh
```

Let the script finish before explaining its output so the requests stay within
the same 10-second window. It prints each curl command, the actual HTTP headers
and body, and a PASS only when the expected status and denial headers match.
Point to these results on camera:

1. Standard POST requests return **201, 201, 429**. The third response identifies
   the `endpoint` scope and has a positive `Retry-After`.
2. Three standard GET requests still return **200**, showing the rejected write
   did not consume organization quota. The fourth GET returns **429** with `org`
   scope because five requests have now been admitted for that organization.
3. Premium GET and PUT requests return **200**, showing another organization is
   unaffected and the item route is integrated.

The script exits nonzero on a mismatch or connection failure. Use
`./scripts/demo.sh http://127.0.0.1:18080` if the demo server uses another port.
For another take, restart the server and run promptly after `Listening`; do not
send other requests with the demo keys during the sequence. If a window reset
interrupts the demonstration, repeat it rather than interpreting the changed
counts as the intended result.

This live sequence demonstrates HTTP behavior through the running middleware.
The unit/concurrency tests establish the atomic accounting properties; the live
demo does not replace them or the incident-load validation below.

## 5. Validate the incident hypothesis

The existing 17 tests establish quota and HTTP behavior. They do not simulate
three hours of sync traffic or measure production capacity. The
[README incident-validation plan](../README.md#planned-validation-against-the-three-hour-sync-incident)
defines that next step:

- Replay a sanitized incident trace, or explicitly label and calibrate a synthetic
  approximation; preserve normal tenants, route costs, concurrency, and retries.
- Check 180 aligned windows with an injected clock for full-duration quota
  accounting. Default standard admissions are bounded by 18,000 total and 3,600
  for any one write method/template in that aligned three-hour interval.
- Separately run a real-time three-hour sync with representative business work,
  baseline/control runs, and normal traffic before and after it. Keep arrivals
  independent of response speed and account for generator lag.
- Include reset bursts and synchronized retries. Track other tenants' latency,
  useful throughput, errors, and service resource use as well as limiter counts.
  Track sync completion and backlog so protecting others does not conceal an
  impossible completion deadline.
- Set numerical service/resource budgets before running and retain the evidence.
  If bursts fail those budgets, revisit token bucket or sliding window; if costly
  in-quota work fails them, assess cost or concurrency controls.

This replay is planned work. The current demo has metadata-only handlers and no
incident trace or production-cost measurements. Do not present passing unit tests
as evidence that the original capacity incident has been resolved.

## 6. Confirm the outcome after rollout and prioritize remaining work

For the proposed production rollout, watch **non-sync tenants' p99 successful
business-request latency during the sync**, using five-minute windows throughout
a full three-hour sync and a baseline matched for route mix and offered load.
Pair it with successful throughput, errors/timeouts, offered traffic, and quota
denials so dropped requests cannot hide a regression. Correlate with attributed
sync CPU/DB work and backlog/completion time. The
[post-deployment plan](../README.md#post-deployment-confirmation-of-the-incident-fix)
defines provisional budgets and the response to a failed gate; instrumentation
and rollout are future work.

Explain the [production priorities](../README.md#known-limitations-and-the-infrastructure-migration)
in order for the assumed customer-facing, multi-replica deployment:

1. Establish trusted tenant identity and TLS before accepting customer traffic.
2. Make quotas atomic across replicas and durable across routine restarts.
3. Prove incident protection with representative costs, telemetry, and the replay.
4. Validate limiter state capacity, contention, and queue behavior at peak load.
5. Verify edge protection for unmetered requests and slow connections.
6. Add burst smoothing if boundary/retry measurements violate service budgets.

The ordering makes the next action explicit. Promote a lower item when measured
load reveals it as the first blocker, and re-rank if the deployment assumptions
change. The curl demo and passing tests are admission evidence; the production
outcome metric establishes whether other tenants remain usable during the sync.
