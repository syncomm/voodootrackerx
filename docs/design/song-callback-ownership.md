# DefaultOutput song callback ownership

The song Audio Unit uses a fresh, single-use callback context for each Start.
The host pins the context and the render core. A successful atomic claim admits
one writer. Rejected calls mark silence, clear the bounded Float32 output and
return without touching musical state. Only a simultaneous claim against a
live writer latches overlap. Control consumes one failure per registration.
A late call on a closed registration cannot fault its successor.

## Handoff and retirement

- The planner decodes diagnostic flags once per category run and carries them
  as two bytes per event in plan order. Before opening admission, control
  copies the keys and prepares shared PCM, envelopes and per-channel storage. Only births
  need full payload inspection on the ordinary Play path. Legacy Loop
  reuses a translated template. Native continuation keeps the existing two
  slots, source generations, actual execution acknowledgement and worker.
- Closing admission precedes Stop. The host checks both admitted and rejected
  calls. Reuse of a stopped unit requires successful Stop, no outstanding call
  and successful callback replacement. Disposal ends the registration.
  This relies on CoreAudio honoring successful unregistration and disposal.
- A failed Start may have delivered audio. A failed Stop, outstanding borrow or
  failed disposal preserves the closed registration and its owners. A later
  control turn retries retirement before Play. A failing final owner remains
  pinned and blocks creation of another unit until retirement succeeds.
  No callback disposes storage or waits for a worker.
- Once quiescent, control can inspect the final C head, expand diagnostics,
  reset voices, join the owned producer and release payloads. A schedule
  replacement retains PCM for any still-referenced voice. A partial admission
  failure retains its exact audible prefix. A missing successor retains its
  existing 5 ms fade. Finite completion remains a separate receipt.

## Bounds and observation

The host negotiates mono or stereo Float32 and the core reserves 16,384 frames.
C renders consecutive spans with at most 256 voice slots. Event work follows
the prepared plan or admitted batch in order, including all due same-frame
writers. Its bound depends on input density. The diagnostic scratch limit of
128 and ring limit of 32,768 bound observations only. Overflow increments the
drop counter and never removes a musical command. Capture stops at its prepared
frame limit. Only the control side creates arrays or files from observations.

The renderer and the serialized readers each own a snapshot slot. An atomic
exchange hands off the third slot without retrying if readers fall behind.
Top-eight summaries travel by value. The renderer owns the private mutable
buffers exclusively until quiescence. For these fields, local
`@exclusivity(unchecked)` annotations avoid first-use Swift thread-local access
tracking. Keep array storage unique, borrow immutable plan values only while
their owners are pinned and never expose a live mutable buffer to inspection.

This boundary covers song output. The isolated editor preview, Wave C numerical
review and strict idle/cold qualification keep their separate contracts.
