# workloads.md: what runs on each Spark, and how it stops and starts

Copy this file to `workloads.md` beside it and write in your own commands.
The skill never guesses how to stop or start your models: it reads this file,
and asks you when something running is not listed here.

## On Spark A

- **What:** `<container or service name>`, what it serves.
- **Idle check:** how to see nothing is in flight (a scheduled job's state, an
  endpoint that lists live requests).
- **Stop:** `<your stop command>`
- **Down check:** `<what proves it is down>`
- **Start:** `<your start command>` (about how long it takes)
- **Up check:** `<health address>` answers, and one real request gets a real reply.
- **Reading to compare before and after:** for example vLLM's
  "GPU KV cache size" log line, and one timed reply to a fixed prompt.

## On Spark B

- (the same lines)

## Across both Sparks

- Anything that needs both Sparks at once (a model split over the cable).
  It is stopped on both before Spark A is updated and comes back only after
  Spark B is done.
