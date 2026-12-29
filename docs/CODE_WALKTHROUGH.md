# Code walkthrough

Start with the design decision, then follow one request through the implementation
and connect the tests to the motivating workload.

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

## 2. Follow the request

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

## 3. Validate the incident hypothesis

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
