# AI usage and iteration log

Date: December 22, 2026. This log distinguishes explicit user feedback from
assistant-generated implementation choices and observed tool results.

## What was requested and generated

Edwin supplied the challenge and requested a senior Java engineer's implementation
plan, then a project directory and working PoC. The assistant generated the initial
runtime code, tests and documentation. The selected design used in-memory fixed
windows, atomic org/endpoint admission, a monotonic clock, finite normalized routes,
external startup configuration and a hard cap on tracked orgs.

## Who directed and generated each part

The retained early log summarizes requests rather than preserving every prompt
or a line-by-line human review record. The attribution below separates those
limits from user instructions recorded during the later revisions.

| Area | User direction established by the record | Assistant contribution and evidence boundary |
| --- | --- | --- |
| Initial scope | Edwin supplied the challenge and asked for a senior Java engineer's plan and a working PoC. | The assistant generated runtime code, tests, and documentation. The summary does not establish which detailed implementation choices were explicitly prescribed in the original challenge. |
| Quota implementation and its rationale | The early summary does not identify a user-prescribed locking primitive or a direction to write the detailed atomicity explanations. | Fixed windows, the synchronized joint check-and-consume, injected clock, bounded canonical keys/state, and their code-level explanations are recorded as assistant design output retained in the implementation. They should not be presented as independently authored user reasoning. |
| Javadoc, inline comments, and exception documentation | The earlier Javadoc-generation prompt and any individual human review of its tags/comments are not preserved here. | Attribute the detailed explanations and exception documentation to the assistant. Their presence in the code does not establish that Edwin supplied each rationale or reviewed each contract. The later source-adjacent ordering diagram has separate, explicit user direction. |
| Build tooling | Edwin explicitly challenged the shell-only build and said Artikulon used Gradle; the correction is quoted below. | The assistant inspected the available setup, adopted the Gradle 8.7 wrapper/JUnit workflow, and ran verification. This is the concrete recorded pushback example. |
| Later documentation and demo revisions | Edwin requested an alternatives paragraph, ordering diagrams alongside code, executable curl commands, an incident validation/outcome metric, ranked production constraints, and a spoken AI pushback beat. | The assistant wrote the paragraphs, diagrams, curl script, and walkthrough updates in response. These instructions establish the requested constraints and presentation; they do not imply that the original locking design or Javadoc wording came from Edwin. |

Here, **retained** means present in the submission. It does not assert individual
human review or approval of every method, rationale comment, or exception tag.
Observed build/test results establish executed checks; specific human review
claims need their own record. For future iterations, record the user constraint,
assistant proposal, explicit correction, scope of human review, and verification
when the change happens, leaving unknown history identified as unknown.

## Specific user redirection

The plan initially proposed Java 21/Spring MVC. Local inspection found Java 17
and no Maven command, and the assistant chose a shell-only Java 17/JDK HTTP build
without checking Gradle. Edwin challenged this: “gradle should installed artikulon
use it”.

Inspection then confirmed global Gradle 4.4.1 and Artikulon's Java-backend Gradle 8.7
wrapper/JUnit 5.10.2. The project was converted to that wrapper and JUnit setup.
Kotlin build/settings files and application packaging were added; the original
shell scripts now delegate to Gradle. Runtime quota logic remained the same.

This is an actual user correction to a tooling assumption. It is not a claim that
Edwin caught a limiter bug, independently reviewed every line, or completed a timed
challenge build. The video should describe actual work and decisions in his own words.
The [required spoken walkthrough beat](docs/CODE_WALKTHROUGH.md#2-required-ai-pushback-example)
provides a short narration of this same correction, with the build files to show.

## Retained choices and trade-offs

* One atomic check of both quotas: denials consume neither; the lock ends before
  handler work. Independent atomic increments are insufficient for that invariant.
* Fixed windows keep the PoC small; their boundary bursts are documented rather
  than presented as a rolling-window guarantee.
* Org + method + canonical route keys prevent per-ID/query bucket growth.
* Capped org state expires only at a new window. Active eviction would reset quota.
* JDK Filter registration keeps rate-limit calls out of individual routes.
* Restart, multi-replica inconsistency, contention, memory/capacity, authentication
  and unequal request cost are stated limitations, with a shared-state migration path.

These are assistant design choices retained in the implementation; they are not
all being attributed to explicit candidate redirections.

## Validation actually performed

1. Initial shell build: 17 checks passed, including concurrent callers and real
   HTTP integration. A separate nine-request sequence verified admission, denial,
   org isolation and valid JSON. A console label initially said ten requests;
   that reporting count was corrected to nine.
2. Gradle conversion: `./gradlew --no-daemon clean build` succeeded with **17 JUnit
   tests, zero failures/errors/skips**, Java 17.0.12 and `-Xlint:all -Werror`.
3. Inspected the application distribution for its launcher and both config files.
   Checked wrapper/compatibility scripts for shell syntax.
4. Launched with offline Gradle using a temporary demo config on an ephemeral
   loopback port. Verified health 200, missing-key 401, writes 201/201/429 with
   endpoint scope and positive Retry-After, and isolated premium GET 200. Bodies
   parsed as JSON. Stopped the temporary server afterward and confirmed its port
   was no longer listening.

The latest source-submission README adds a configuration reference, complete config
example, route table, integration snippet and portable reviewer commands. The
submission uses an explicit source-file list, excluding local build caches, IDE
metadata and unrelated nested project scaffolds. No remote submission, repository
publication, video, PR or deployment was performed during that initial build session.

## Documentation review — December 29, 2026

Review feedback identified two evidence gaps: the algorithm alternatives appeared
only as future migration options, and the verification results did not specify how
to check the three-hour sync incident. The README now places an explicit algorithm
comparison before integration and includes a workload, control, measurement, and
acceptance plan for incident validation. A tracked code walkthrough links the
decision to the request path, existing tests, and proposed replay.

The retained record starts with fixed windows; no earlier comparison or benchmark
of token bucket and sliding window is recorded. The new comparison documents the
current rationale for retaining fixed windows and the evidence that would cause
that choice to change. It does not rewrite the implementation history. No incident
trace replay, three-hour load test, or comparative algorithm benchmark was run as
part of this documentation update. The proposed simulation, load scenarios, and
service budgets are future validation work, not additional passing tests or
measured production results.
