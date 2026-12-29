# solve3D on a small workstation: table for the supplementary information

Made 2026-12-29 from campaign `head1` of `../planned/solve3D_validation_report.md` (SIMPLE at `fafbaf592`, the
rows of `solve3D_validation_results.tsv` with campaign `head1`). The same numbers, one column per value, are in
`solve3D_validation_dell_supplement.tsv`.

## The machine

| item | value |
| --- | --- |
| Computer | Dell Pro Max Micro (FCM2250), a micro form factor desktop |
| Processor | Intel Core Ultra 9 285: 24 cores (8 performance, 16 efficiency), 24 threads |
| Memory | 64 GB (62 GiB usable) |
| GPU | NVIDIA RTX PRO 2000 Blackwell, 16 GB (16,311 MiB) |
| Storage | NVMe solid-state drives |
| System | Oracle Linux Server 8.10, kernel 4.18; NVIDIA driver 620.70.10, CUDA 13.5, cuDNN 9.26 |
| Compiler | GNU Fortran 15.3 |

## The table

| data set | particles | symmetry | box (px), pixel (Å) | options | CPU: agreement / resolution (Å) / time (min) | GPU: agreement / resolution (Å) / time (min) | speed-up | peak memory, host / GPU (GiB) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| streptavidin | 5,990 | D2 | 128, 1.072 | defaults | 0.934 / 2.92 / 10.5 | 0.897 / 2.74 / 5.5 | 1.9× | 8.0 / 4.4 |
|  |  |  |  | `automsk=nu envfsc=yes` | 0.931 / 2.74 / 10.8 | 0.895 / 2.74 / 5.3 | 2.0× | 8.0 / 4.1 |
| β-galactosidase | 4,747 | D2 | 256, 1.275 | defaults | 0.997 / 3.47 / 10.8 | 0.995 / 3.47 / 6.2 | 1.7× | 14.2 / 11.4 |
|  |  |  |  | `automsk=nu envfsc=yes` | 0.996 / 3.40 / 10.8 | 0.996 / 3.40 / 6.1 | 1.8× | 13.3 / 12.3 |
| PfCRT | 16,787 | C1 | 300, 1.035 | defaults | 0.855 / 3.98 / 40.8 | 0.814 / 4.03 / 18.6 | 2.2× | 14.2 / 12.9 |
|  |  |  |  | `automsk=nu envfsc=yes` | 0.876 / 3.83 / 38.8 | 0.875 / 3.79 / 22.1 | 1.8× | 15.5 / 13.2 |
| embb | 47,116 | C1 | 256, 1.000 | defaults | 0.927 / 3.51 / 31.0 | 0.927 / 3.51 / 16.1 | 1.9× | 12.1 / 11.5 |
|  |  |  |  | `automsk=nu envfsc=yes` | 0.930 / 3.51 / 29.4 | 0.928 / 3.46 / 15.7 | 1.9× | 12.6 / 12.4 |
| exp_gate | 97,943 | C1 | 288, 0.822 | defaults | 0.940 / 3.43 / 31.6 | 0.935 / 3.48 / 18.9 | 1.7× | 13.2 / 13.3 |
|  |  |  |  | `automsk=nu envfsc=yes` | 0.940 / 3.48 / 32.4 | 0.935 / 3.48 / 19.1 | 1.7× | 14.1 / 11.9 |
| msp1 | 126,584 | C1 | 288, 1.073 | defaults | 0.968 / 3.36 / 40.7 | 0.967 / 3.36 / 24.4 | 1.7× | 13.0 / 12.1 |
|  |  |  |  | `automsk=nu envfsc=yes` | 0.967 / 3.36 / 41.8 | 0.966 / 3.36 / 25.4 | 1.6× | 14.8 / 12.7 |
| apoferritin | 200,004 | O | 308, 0.693 | defaults | 0.957 / 2.11 / 31.8 | 0.956 / 2.11 / 18.7 | 1.7× | 17.3 / 14.1 |
|  |  |  |  | `automsk=nu envfsc=yes` | 0.957 / 2.16 / 32.1 | 0.955 / 2.16 / 19.0 | 1.7× | 16.9 / 13.4 |

**Legend.** Each cell is one run of `solve3D`, from the particle stack to the final map, with random seed 1.
*CPU* is `mlx=no`, *GPU* is `mlx=yes`; both ran with `nparts=0`, which lets the program choose its processes and
threads for the machine. *Agreement* is the fraction of the particles whose orientation lies within 10 degrees of
the reference orientation, the reference being the consensus of ten CPU runs of the same data set
(`ptcl_consensus_report`). *Resolution* is where the corrected Fourier shell correlation of the half maps falls
to 0.143. *Time* is wall-clock time of the whole run. *Speed-up* is the CPU's time over the GPU's. *Peak memory*
is the larger of the two runs' peaks of the machine's memory in use (sampled every 5 s), and the GPU run's peak
of device memory (sampled every 2 s). All 28 runs completed.

**Totals.** The fourteen CPU runs took 6.6 h and the fourteen GPU runs 3.7 h. The speed-up is between 1.6 and
2.2, with a median of 1.75. The largest set, 200,004 particles of 308 pixels, peaked at 17.3 GiB of host memory
and 14.1 GiB of the card's 15.9 GiB.

**Limits of the table.** One seed per cell, so it shows no spread: a difference of 0.01 in agreement or of one
shell in resolution between two cells is not a finding. The two cells that differ by more (streptavidin on the
GPU, PfCRT on the GPU with the defaults) are in the report's section "Open".
