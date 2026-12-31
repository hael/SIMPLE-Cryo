# `gpu_route` fails on CUDA: one gate of the volume student under reduced-precision products

Status, 2026-12-30: investigated on `new-box1`, cause found, nothing changed. Open: how the test should judge gradients
(section 5), for the maintainer. For the flex work the maintainer accepted "no failure beyond this one" as the gate.

## 1. The failure

`simple_exec test=gpu_route mlx=yes` fails one of 3575 assertions, in suite `network device`, case `volume`: "the kernels',
gate biases' and readout map's gradients are the host's". It measures 3.20E-02 against `KERNEL_BOUND` = 2.E-02
(`src/main/learn/simple_hhcnn_device_tester.f90`). The number is the same in every run, at 1, 24 and 112 threads.

- Card: RTX PRO 5000 Blackwell, driver 580.105.08. Build: `0b318d32b`, Release. `src/main/learn` is the same on `994339c7c`.
- It is not new: `completed/particle_store.md` records the same failing check on an earlier commit.
- The same check gave 4.1E-03 on the M5 when the test was written (`completed/students_on_card.md`), and passes on an M3 Pro
  with 2.4E-06 (build `b2aa3e04e`).

## 2. The cause

MLX multiplies float32 matrices, and on CUDA also convolves, in the reduced-precision format TF32 unless
`MLX_ENABLE_TF32=0` (`mlx/utils.h`, `mlx/backend/cuda/conv.cpp`, `gemms/cublas_gemm.cpp`). TF32 keeps 10 mantissa bits, a
rounding of up to 4.9E-04 of a value. SIMPLE sets no such variable, by decision.

| `volume`, GPU against host | TF32 on (default) | `MLX_ENABLE_TF32=0` |
| --- | ---: | ---: |
| Sample losses | 2.6E-05 | 9.2E-08 |
| Kernels, gate biases, readout map (the failing check) | 3.2E-02 | 1.6E-06 |
| Feature volume | 7.0E-04 | 3.1E-07 |
| Scale | 8.6E-04 | 0 |

So the GPU code computes the right gradient. One value makes the maximum: the bias of channel 12 in block 3, 2.6076E-02 on the host and
2.4884E-02 on the GPU. The other biases of that block agree to about 2E-03 or better, relative to the block's largest.

That difference is one gate. The modulus gate passes `max(|z| + b, 0)`. Its output is continuous at the threshold, but the gradient
of `b` is not: an open gate contributes a whole term, a shut one nothing.

- On the host the gate at channel 12, angle 2, ring 8, sample 3 is open by 2.4E-04 of its modulus, less than TF32 resolves.
- Its term is 1.185E-03. The GPU's gradient is lower than the host's by 1.192E-03.

The flip itself was not read from the GPU. It is inferred from the match of the two numbers; no other gate of that channel is within
1.0E-03 of its threshold.

## 3. How often it happens

The same comparison on 40 random networks of each kind (seeds 0 to 39; seed 0 is the test's). Largest error of kernels, biases and map,
over the networks whose best rotations are all the host's:

| Network | Median, TF32 on | Largest, TF32 on | Above 2E-02 | Largest, TF32 off |
| --- | ---: | ---: | ---: | ---: |
| class student | 5.6E-03 | 1.2E-01 | 3 of 40 | 2.7E-04 |
| `hhcnn` | 6.9E-03 | 8.1E-01 | 5 of 40 | 8.9E-04 |
| `hhcnn`, tiny | 1.2E-03 | 5.2E-02 | 2 of 40 | 1.8E-05 |
| `radial` | 1.1E-03 | 3.2E-03 | 0 of 40 | 3.5E-06 |
| `volume` | 4.8E-03 | 5.3E-02 | 5 of 38 | 8.9E-06 |

- With TF32, 15 of 198 networks exceed the bound; without it, none of 200. That the other cases pass at seed 0 is partly luck.
- The host does the same to itself: with its kernels and input perturbed by random amounts of TF32's size, 57 of 196 networks exceed 2E-02.
- No useful larger bound exists: the worst case is 0.81.

## 4. What it means for training

In the test every weight with a clear gradient takes the host's optimiser step (12,238 weights of `volume`, none different), and losses and
logits agree to 5.4E-04 or better. This is gradient noise at a few weights, not a bias that was seen. Whole trainings on CUDA were not
compared with the host here. `completed/students_on_card.md` has that comparison for the M5 only.

## 5. Proposal

1. Keep the default run (TF32 on), but there judge losses, logits, templates, scale and the clear optimiser steps, and only report the
   gradients of kernels, biases and map. The test already treats best rotations that differ in that way.
2. Judge those gradients in a run with `MLX_ENABLE_TF32=0`, with a bound of 2E-03 in place of 2E-02. All 200 networks above pass it, and a
   real error in the derivative is caught ten times earlier than now. MLX reads the variable once a process, so this is a
   process of its own: a step of `scripts/run_mlx_qualification.sh`, which leaves the CTest budget alone.

Not advised: raising the bound (section 3), or another seed for `volume` (it hides the case until the next library or card).

**First to settle for 2:** with TF32 off another check of the suite fails. The forward pass of `test_memory: hhcnn` peaks at 592,833,792
bytes against 281,241,764 charged (2.11 times; 0.62 with TF32 on). MLX then rules out cuDNN's tensor-core
convolutions, so another algorithm with a larger workspace is the likely reason. That was not checked. It
does not concern a default run, but it matters to anyone who sets the variable for a real one.

## 6. Reproduce

Each run takes seconds. On `new-box1`, in an empty folder, after `source ~/tmp/flexenv.sh`:

```bash
simple_exec test=gpu_route suite=network_device mlx=yes                      # fails: 3.20E-02
MLX_ENABLE_TF32=0 simple_exec test=gpu_route suite=network_device mlx=yes    # 1.6E-06; the memory check fails
```

Logs and scratch programs are in `/usr/local/data2/hans/netdev_tf32`: `tf32_default` and `tf32_off` (the two runs above), `seeds` (section 3:
the changed tester, its program, the logs and `stat.py`) and `gate` (section 2: the gates near their threshold, in `log.txt`).
The scratch programs run the 40 seeds, or the gate listing, before the normal suite.
