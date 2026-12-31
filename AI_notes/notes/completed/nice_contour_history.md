# NICE contour history and density statistics

The viewer records committed source-unit contours per loaded map. Slider and histogram previews update the surface immediately and commit at the native change event. Numeric edits and bookmark recalls use the same history. Undo/redo applies the normal contour input path; it does not reset the view or add another history entry. A new edit after undo discards the forward history.

The authorized volume routes accept a density statistics query. They compute the population mean and standard deviation from finite original voxels before display masking and quantization. Mapped I/O and merging block moments bound temporary array size. Only version-matched responses permit browser caching. A missing source range, zero variance, or a failed statistics request leaves the readout unavailable.

The browser test checks sigma values against an independent binary-density phantom, drag grouping, initial history, bookmark recall, undo, redo and branching. The statistics test spans blocks and includes nonfinite and constant data.
