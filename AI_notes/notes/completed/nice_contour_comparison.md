# Side-by-side contour comparison

The second Mol* viewer is created on demand for the selected versioned map.
Both panes use the same signed-to-unsigned voxel shift and contour conversion.
Each viewer owns its isosurface transform. Pointer, wheel and keyboard events
select the camera driving synchronization. Its draw subscription copies changed
camera snapshots to the peer. Closing comparison or changing the map disposes
the second viewer, subscriptions and observers.

The browser test saves two contours, observes both Mol* surface transforms,
and drives rotation, pan and zoom with real pointer input. The same exercise
ran on the streptavidin job with density levels 1.4353 and 2.1843.

The right reconstruction selector lists job states of the active volume kind.
The two-state regression compares rendered voxel arrays against both source maps
and exercises camera gestures and contour edits with those distinct maps loaded.
