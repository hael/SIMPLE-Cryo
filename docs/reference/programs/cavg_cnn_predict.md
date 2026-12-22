# cavg_cnn_predict

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

**Classify Class Averages with the CNN.** `cavg_cnn_predict` is a program that runs the class-average CNN of scripts/sscnn on the class averages of a project and their even and odd halves, and writes each class's probabilities and group to cavg_cnn_predictions.txt. It reads the project and changes nothing in it.

It works on a SIMPLE project. Run it in the folder that holds the project file, or name the file with `projfile=`.

```text
simple_exec prg=cavg_cnn_predict \
  infile=<file> \
  nthr=<number>
```

## Required inputs

| Input | Description |
| --- | --- |
| `infile` | Class-average CNN weights. Weights file of the class-average CNN, exported by scripts/sscnn/export_fortran.py. |
| `nthr` | Number of threads per computing node, give 0 if unsure. Number of shared-memory OpenMP threads with close affinity per partition. Typically the same as the number of logical threads in a socket. |
