# Restarting streams and registering workers after executable consolidation

NICE keeps a master script for each stream. Restarting an older job ran the removed launcher,
and a queued job with a zero heartbeat never timed out. Restart now replaces the executable of
one direct legacy master command by atomic rename. Preserve every other byte and the file mode.
Leave a wrapped or repeated legacy command for the operator and report the script path.
A failed migration or submission rolls back the queued state. The Batch rejection test keeps
the real executable and category check while supplying a small UI fixture.

The queue hands the executable to the shell as a single quoted word. It passes the raw path to
resident lanes. Local cancellation and exit-status fixtures therefore need executable files.
Use an install path with both a space and an apostrophe to check worker launches and part scripts.

The original worker failure was intermittent. A local connection to the first advertised address
completed the handshake but timed out reading four bytes, even outside SIMPLE. The second
address carried data. The operating-system cause remains unknown. A controlled pair of listeners
showed the old worker sent all five heartbeats to the first listener when it closed without a reply.
With the fix, both a closed connection and a silent listener led to a heartbeat at the second address.
The [worker policy](../../policies/persistent_worker_policy.md) records retry order and startup
failure detection. For the negative test, point every submitted worker at a loopback port bound by a socket
that is not listening. Every worker and the polling master must fail. Queue delay alone is not a failure.

On macOS the old stream job resumed heartbeats with the old binary off PATH. Both builds reported
a failed stop with an empty movie directory, a separate issue. A local submission stand-in ran
two parts with two threads each for FePt refine3D with and without workers, simulated movie
preprocessing and SINGLE motion correction. All eight part statuses were zero. Each run added
one public history entry with no part entries or nested run folders. No real scheduler or
cross-host worker pool was exercised.
