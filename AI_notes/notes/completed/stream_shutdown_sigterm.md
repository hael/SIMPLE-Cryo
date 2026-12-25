# Preserving a stream stage's exit status during shutdown

The [restart check](one_executable_restart_and_workers.md) exposed a failure after NICE
requested a clean stop. All seven stage logs ended in `NORMAL STOP`. In a traced macOS run,
the master reaped four of those children with signal 15. The final heartbeat reached NICE
with status `failed`.

The master can send SIGTERM again in the same pass that first asks a stage to stop, then
on later passes while the stage runs. The commander restored the default signal action
before writing its last log line. A repeated signal could end the process during the
remaining cleanup. Sending only one signal prevented the failure in an experiment, but
the [stream IPC policy](../../policies/stream/ipc_policy.md) requires retries.

Only the forked stage marks its handler for retention. This keeps SIGTERM harmless during
log closure and memory monitor shutdown. The master still enforces the timeout with SIGKILL,
and the heartbeat still uses the actual child status.

`simple_exec test=forked_process suite=stream_heartbeat` runs a single-threaded stage that
sends itself SIGTERM, verifies the stop flag, runs the commander's restore step and sends the
signal again. Before the fix the clean exit and a deliberate exit 23 both became −15.
The test checks the exit codes and the corresponding heartbeat states, and checks that an
in-process caller still restores the default action.

The focused suite passed ten consecutive runs in the macOS Release build with MLX. In a
temporary NICE workspace, stopping an empty stream and then restarting and stopping it with
five simulated movies both produced `finished` for all seven stages and the master. The
second run checked shutdown after movie detection, without waiting for a full analysis.
