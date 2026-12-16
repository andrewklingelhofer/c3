# Otoni roadmap — fast control from the first frame

Planning baseline `c8ee724` · iPhone, iPad and Mac · Proposed targets, pending device measurements

See the [implementation and verification report](PERFORMANCE.md) for what has shipped in source and which goals still need device measurements.

## What should feel different

Open a paired Mac and see a usable screen quickly, even away from home. Pick a field with the trackpad, type, and return to voice without losing your place. When a call arrives or Wi-Fi drops, the Mac releases held controls and the mic stays off. The phone always tells you whether you are viewing, controlling, or speaking.

**First release priority** — make Stop responsive during heavy input, eliminate avoidable connection waits, and keep speech in order. Ship those improvements before adding more platforms or changing the wire format.

## Scorecard

Compare the same hardware, build configuration, content and network against the pinned baseline. All speedups below are hypotheses. Report absolute times and measured ratios together.

| User outcome | Starting evidence | Proposed release target |
| --- | --- | --- |
| Get a picture when direct video stalls | [HostConnection](../Apps/iOS/Sources/HostConnection.swift) arms a 7 s timer after authentication. Explicit failures may fall back sooner. | **10× less fallback delay** in the silent-stall test. Request fallback within 700 ms p95 after authentication. First visible frame within 1.5 s p95 on the controlled 80 ms RTT relay. |
| Stop while long text is typing | [InputInjector](../Apps/Mac/Sources/InputInjector.swift) runs input serially. 4,096 ASCII characters take 256 chunks × 4 ms of sleep, about 1,024 ms before event overhead. | **100× less host queue wait** in the blocked-input test. Target ≤10 ms p95 from receipt to starting Stop handling. Require a measured baseline/new ratio ≥100 to claim it. Measure actual agent stop separately. |
| Point and see the result | The phone draws a local ring. Ping and ring movement do not measure a remote change. | Local ring within one display refresh p95. Touch to visible Mac response ≤80 ms p95 on LAN and ≤200 ms p95 on the controlled relay. |
| Recover after a network change | Closing the selected channel currently ends in a failure state. | After a viable route returns, usable picture within 2 s p95 and ≥99 successful recoveries in 100 automated changes. No duplicate actions or automatic mic restart. |
| Speak without losing the beginning | [VoiceStreamer](../Apps/iOS/Sources/VoiceStreamer.swift) sends 40 ms chunks. The Mac can hold speech during startup. | Zero reordered, duplicated or cross-session chunks in deterministic tests. Warm phone capture to Mac playout ≤120 ms p95 on LAN. Report cold Skydive readiness separately. |
| Complete real tasks with less effort | No usability baseline yet. | Aim for **10× fewer failed attempts** across the task suite. Also target ≥95% first-try success and halve median completion time for repeat workflows. If failures are rare, publish counts and skip unstable ratios. |

Internet transit, display refresh and third-party agent startup limit end-to-end results. A 100× queue improvement only applies to the measured contention case.

## Delivery order

### 0 · Build a repeatable baseline

- Extend [Perf](../Apps/Mac/Sources/Perf.swift) and [otoni-cli](../Packages/OtoniKit/Sources/otoni-cli/OtoniCLI.swift) with opt-in, monotonic timing and a machine-readable summary. Track attempt, route, media path, frame sequence and input class. Exclude text, images, audio, device identifiers, tickets and URLs.
- Mark connection start, authenticated, first frame received, decoded, displayed and first confirmed input. For Stop, split transport, queue wait, dispatch and observed stop. Ping bypasses the input queue in [ClientSession](../Apps/Mac/Sources/ClientSession.swift), so add a real queue probe.
- Use a test Mac window that changes a numbered tile after a click. Verify the remote response with a high-speed camera or a phone-side detector in test builds. Never subtract unsynchronized device clocks. Use synthetic audio markers and a loopback recording for playout timing.
- Produce a baseline report with p50, p95, worst case, raw sample counts, failures, CPU, energy, memory and bytes per minute. Record hardware, OS, refresh rate, build SHA and network profile.

**Exit** — reproduce both slow paths and capture at least one full input-to-display trace on each media path. If a hypothesis fails, reprioritize using the measured breakdown.

### 1 · Keep Stop and pointer input responsive

1. Add an injectable input sink and clock. Start a 4,096-character ASCII insert, then enqueue Stop immediately after the first chunk starts. Assert that Stop cancels the remainder and any pending Return. Test emoji, combining marks, newlines and host switching.
2. Replace long blocking sleeps in [InputInjector](../Apps/Mac/Sources/InputInjector.swift) with cancellable, scheduled chunks. Keep ordinary text and keys ordered. Give Stop, button release, mic end and disconnect a path between chunks. Invalidate old callbacks on session changes. Measure the separate Skydive bridge queue too.
3. In [HomeView](../Apps/iOS/Sources/HomeView.swift), update the ring immediately and coalesce unsent pointer moves once per refresh. Accumulate scroll deltas. Flush position before button transitions. Avoid sending an unchanged pointer position on every scroll tick.
4. Stress with simultaneous typing, dragging, speech and video. Verify the final pointer location, exact key order, balanced mouse buttons and zero post-cancel input. Keep clipboard-based insertion opt-in because it changes user state.

**Exit** — pass the queue and touch targets without losing intentional actions. A fast queue acknowledgment alone does not count as a stopped agent.

### 2 · Show a usable Mac sooner

- Keep the existing route race. Track transport readiness separately from authentication and actual video presentation. Handle zero routes, a socket that opens but never authenticates, and WebRTC that connects without a frame. Ignore callbacks from replaced attempts.
- Start with a 700 ms fallback deadline on previously poor routes and explicit stall fixtures. Tune the deadline from successful direct starts. Cache only coarse route performance locally. Compare direct connection success before enabling it broadly.
- Today [HostConnection](../Apps/iOS/Sources/HostConnection.swift) closes its peer on fallback and [ClientSession](../Apps/Mac/Sources/ClientSession.swift) switches media producers. First ship a bounded sequential fallback. If that sacrifices direct success, prototype a single fresh preview frame alongside negotiation with shared capture and negotiated support. Avoid two continuous encoders.
- On transient loss, cancel stale work, release input, end voice and reconnect with bounded backoff and jitter. Never retry an explicit disconnect, revoked pairing or rejected identity. Never replay text, clicks, speech or one-time pairing requests.

**Exit** — meet the fallback and recovery targets. Direct first-frame p95 must stay within 5% of baseline and direct success within one percentage point.

### 3 · Protect voice and video under load

- **Voice first.** In [InputInjector](../Apps/Mac/Sources/InputInjector.swift), the holding flag clears 300 ms before queued samples drain. Fresh speech can overtake earlier speech. Use one ordered, session-scoped buffer through settling and draining. Cancel delayed work on Stop. Preserve a time-based cap, signal timeouts and verify silence after shutdown. Then compare 40, 20 and 10 ms packetization for latency, dropouts and energy.
- **Fresh video.** [GlanceStreamer](../Apps/Mac/Sources/GlanceStreamer.swift) already skips frames before encoding. Preserve that behavior. [HostConnection](../Apps/iOS/Sources/HostConnection.swift) acknowledges before display and [VideoSink](../Apps/iOS/Sources/VideoSink.swift) counts enqueue success. Measure renderer backlog separately. Bound JPEG decode concurrency and discard obsolete completions. For H.264, preserve reference dependencies and request a keyframe on loss of sync.
- **Adapt instead of raising caps.** Test the current 30 fps, 2.5 Mbps, six-frame relay window against smaller windows and adaptive bitrate. Favor fresh motion during drag and crisp text when stationary. Keep Low Data available. Measure static text legibility, dropped frames, thermal state and data use.
- **Transport only if justified.** Profile JSON, base64, encryption, copies and main-thread work before changing codecs or channels. If serialization dominates, prototype negotiated binary media with authenticated framing, bounded lengths and a legacy fallback. Preserve encryption, replay checks, rate limits and compatibility. Never send button-up or Stop over a lossy channel.

**Exit** — no growing queue in a 30-minute session, no stale video after reconnect, no speech ordering errors, and no more than 10% extra energy or transfer for equivalent quality without an explicit user choice.

### 4 · Make common tasks easier than reaching for the Mac

| Priority | Workflow | Acceptance test |
| --- | --- | --- |
| P0 | One-handed control | Keep the focused field visible above the keyboard. Preserve pointer position between Keys and Trackpad. Show a persistent Stop and a clear mic state. A manual takeover cannot accidentally interrupt an active agent. |
| P0 | Setup and recovery | A preflight screen checks screen access, Accessibility, mic and available routes. Give one specific recovery action for each failure. Explain when the Mac is asleep or unreachable without guessing which occurred. |
| P1 | Repeat work | Offer editable shortcut rows for terminal, browser and editor. Start with explicit user selection. Add pinned Macs, display selection, precision pointer speed and left-handed layout. Keep Return separate from Type. |
| P1 | iPad and accessibility | Add hardware keyboard and pointer support, VoiceOver navigation, larger targets and Dynamic Type. Verify modifiers release on interruptions and local device shortcuts remain usable. |
| P2 | Optional expansion | Evaluate on-device dictation, a direct-only profile, Shortcuts and a Watch companion after measuring demand. Defer remote unlocking and unattended actions pending a separate trust review. |

Run five tasks on both builds with the same participants and alternate build order. Connect to a paired Mac, select and edit text, switch apps and undo, interrupt a voice task, and recover from a route change. Record taps, time, errors and whether assistance was needed. Report tasks the baseline cannot perform separately.

## Verification and rollout

- **Lab matrix** — LAN ≤10 ms RTT, controlled relay 80 ms RTT, impaired path 150 ms RTT with 2% loss and 30 ms jitter, and a Wi-Fi to cellular handoff. Test direct WebRTC, relay H.264 and JPEG independently. Split cold and warm starts. Include an older supported phone, a high-refresh phone and iPad.
- **Repeatability** — use `OTONI_DEBUG_SYNTHETIC=1` with a non-sensitive test desktop for motion, `OTONI_FORCE_GLANCE` to reproduce a stalled direct path and Debug `debugOnlyRoute` to isolate routes. Confirm the actual media path in traces. Use 100 attempts per scored startup/recovery profile and at least 1,000 input events per steady-state profile. Count timeouts and failures separately alongside successful timing samples.
- **Continuous checks** — run deterministic scheduler, pointer, voice and recovery tests on every change. Run the full Swift package and Xcode builds on macOS, relay typecheck and end-to-end tests for transport changes, then real-device sessions before release. Test old phone/new Mac and new phone/old Mac.
- **Rollout** — land instrumentation, input scheduling, fallback, recovery and media tuning independently. Put adaptive policies behind reversible switches. Roll back immediately for unintended input, stuck buttons, stale audio, incorrect host selection or loss of Stop. Keep the old path available until the new one passes the same matrix.

## Next engineering handoff

Run the Apple build checks and device matrix in the [verification report](PERFORMANCE.md). Use measured first-frame, input-to-display, audio and energy results to tune the default policies before release.
