# NICE surface measurement list

Each completed pick pair supplies both the map-space annotation and one table
row. The row displays the Euclidean distance and both Cartesian endpoints in Å.
Per-row copy exports these seven numeric fields with a TSV header. Deletion
removes the matching pair and redraws the overlay, preserving surviving IDs.
Resetting the measurements also clears the table.

The browser regression test picks two pairs on an anisotropic calibration map,
checks coordinates, distance and clipboard output, and removes each row.
On streptavidin, the two measurements were 25.95 and 34.65 Å. Deleting the
first preserved the second row and its endpoints.

Measurements persist as individual localStorage records scoped by SIMPLE user and
versioned map URL. The viewer restores full-precision endpoints on load. Clearing
the display during navigation leaves records intact. Explicit deletion removes them.
