# Programs

<!-- Written by scripts/command_reference.py from the program registry. Do not edit. -->

Every program of SIMPLE and SINGLE, with what it does. Look here for the inputs of a program you already know you need. To find out which programs to run, and in what order, start with the [guides](../../guides/index.md).

A program is run by its executable, with its name and its inputs written as `key=value` in any order:

```text
simple_exec prg=<program> key1=value1 key2=value2
```

Adding `usage=yes` prints the inputs of a program in the terminal.

A page lists the required inputs first, then the options from the common ones to those for developers. A dash in the column of defaults means that no default is given here: the option is off, or the description says how the value is chosen. For a size, a count or a resolution limit, a default of `0` usually means that the value is not set. Some programs choose a value of their own for an input that is not given, so give an input explicitly when its value matters.

## simple_exec

Single-particle cryo-EM, from movies to maps, and the processing beside the microscope while it collects data (the stream programs).

### Project Management

| Program | What it does |
| --- | --- |
| [consolidate_particles](consolidate_particles.md) | Copies the active particles into one stack. *For developers.* |
| [export_relion](export_relion.md) | Export a SIMPLE project for use in RELION. |
| [export_starproject](export_starproject.md) | Export a SIMPLE project and its metadata in STAR format. |
| [extract_subproj](extract_subproj.md) | Extraction of a subproject of time-series of metallic nanoparticles. |
| [fix_projfile](fix_projfile.md) | Bring a project from an earlier release to the current stack-index contract. *For developers.* |
| [import_boxes](import_boxes.md) | Import EMAN box coordinates into a SIMPLE project. |
| [import_cavgs](import_cavgs.md) | Import 2D class averages into a SIMPLE project. |
| [import_movies](import_movies.md) | Add movie data and optional box coordinates to a SIMPLE project. |
| [import_particles](import_particles.md) | Add extracted particle images and metadata to a SIMPLE project. |
| [import_starproject](import_starproject.md) | Import project metadata from a STAR file into a SIMPLE project. |
| [merge_projects](merge_projects.md) | Merge selected SIMPLE projects with compatible fields. |
| [new_project](new_project.md) | Create a project directory and initialize its SIMPLE metadata file. |
| [print_project_field](print_project_field.md) | Print a selected orientation field from a SIMPLE project. |
| [print_project_info](print_project_info.md) | Print metadata and contents of a SIMPLE project. |
| [prune_project](prune_project.md) | Discard deselected particles and stacks from a project. |
| [reimport_particles](reimport_particles.md) | Re-import denoised particle stack. *For developers.* |
| [replace_project_field](replace_project_field.md) | Hard substitution of project field. *For developers.* |
| [select_micrographs](select_micrographs.md) | Select a micrograph subset from an existing project. |
| [select_particles](select_particles.md) | Select top-scoring particles with balanced viewing directions. |
| [selection](selection.md) | Reports external selection through state 0/1 tags to project. |
| [update_project](update_project.md) | Update project settings or relocate project data. |
| [write_mic_filetab](write_mic_filetab.md) | Writes a filetable of state &gt; 0 micrographs. *For developers.* |
| [zero_project_shifts](zero_project_shifts.md) | Zero particle shifts in a SIMPLE project. *For developers.* |

### Pre-processing

| Program | What it does |
| --- | --- |
| [assign_optics_groups](assign_optics_groups.md) | Assign optics groups from microscope metadata. |
| [ctf_estimate](ctf_estimate.md) | Fit CTF parameters from micrograph power spectra. |
| [extract](extract.md) | Extract particle images from integrated micrographs. |
| [fractionate_model](fractionate_model.md) | Generate 2D class averages or 3D reconstructions of particle fractions. |
| [gen_pspecs_and_thumbs](gen_pspecs_and_thumbs.md) | Generate power spectra and thumbnails of integrated movies. *For developers.* |
| [motion_correct](motion_correct.md) | Correct anisotropic motion and optionally dose-weight movie frames. |
| [particle_sieving](particle_sieving.md) | Automatically retain high-quality particles with the sieving workflow. |
| [particle_sieving_2](particle_sieving_2.md) | Sieve particles: a seed solve2D, CNN junk labels and the class student for the rest. *For developers.* |
| [pick](pick.md) | Find particles in micrographs using 2D reference templates. |
| [preprocess](preprocess.md) | Run motion correction and CTF estimation in sequence. |
| [reextract](reextract.md) | Re-extract particles using refined positions from integrated micrographs. |

### Refine 2D Workflows

| Program | What it does |
| --- | --- |
| [center_ptcls](center_ptcls.md) | Centre particle images at scale. |
| [cls_expansion](cls_expansion.md) | Split 2D classes with a per-class low-rank covariance model. |
| [make_cavgs](make_cavgs.md) | Create class averages from aligned particle images. |
| [map_cavgs_selection](map_cavgs_selection.md) | Map class average selection to particles in project file. |
| [refine2D](refine2D.md) | Refine 2D class averages from particle images. |
| [sample_classes](sample_classes.md) | Probabilistic sampling of particles based on class statistics. |
| [solve2D](solve2D.md) | De novo 2D class-average determination from particle images. |
| [solve2D_chunks](solve2D_chunks.md) | Independent solve2D analysis of particle subsets. |
| [validate_class_student](validate_class_student.md) | Validate the class student: solve2D teacher, training, prediction. *For developers.* |
| [write_classes](write_classes.md) | Writes the class averages and the individual (rotated and shifted) particles part of the class. *For developers.* |

### Class Average Processing

| Program | What it does |
| --- | --- |
| [cavg_cnn_predict](cavg_cnn_predict.md) | Class-average CNN: junk, secondary structure or likely protein per class. |
| [cluster_cavgs](cluster_cavgs.md) | Analysis of class averages with affinity propagation. |
| [cluster_cavgs_selection](cluster_cavgs_selection.md) | Analysis of selected class averages with affinity propagation to prepare for match_cavgs. |
| [cluster_stack](cluster_stack.md) | Analysis of class averages with k-medoids. |
| [match_cavgs](match_cavgs.md) | Analysis of class averages with k-medoids. *For developers.* |
| [match_stacks](match_stacks.md) | Analysis of class averages with k-medoids. *For developers.* |
| [model_cavgs_rejection](model_cavgs_rejection.md) | Model-driven rejection of class averages. |
| [select_clusters](select_clusters.md) | Select particle clusters from a SIMPLE project. *For developers.* |

### Solve 3D Map Determination

| Program | What it does |
| --- | --- |
| [noisevol](noisevol.md) | Generate one or more white-noise volumes. |
| [solve3D](solve3D.md) | De novo 3D map determination from particle images. |
| [solve3D_addon](solve3D_addon.md) | Extend a solve3D solution with the particles of a superset project. |
| [solve3D_cavgs](solve3D_cavgs.md) | De novo 3D map determination from 2D class averages. |
| [validate_pose_student](validate_pose_student.md) | Validate pose-student predictions on held-out particles. *For developers.* |

### Refine 3D Workflows

| Program | What it does |
| --- | --- |
| [refine3D](refine3D.md) | Refine a 3D structure from particle images by projection matching. |
| [refine3D_auto](refine3D_auto.md) | Automatically refine a single 3D structure from particle images. |

### Heterogeneity Analysis

| Program | What it does |
| --- | --- |
| [classify3D_refs](classify3D_refs.md) | Classify particles against supplied references and reconstruct the resulting state maps. |
| [flex_pca](flex_pca.md) | Projection-aware covariance heterogeneity states. |
| [ptcl_consensus](ptcl_consensus.md) | Combine corresponding particle solutions. *For developers.* |
| [ptcl_consensus_report](ptcl_consensus_report.md) | Score a project against a particle consensus reference. *For developers.* |
| [refine3D_states](refine3D_states.md) | Refine conformational states from a same-lineage particle orientation scaffold. |
| [refine3D_states_cavgs](refine3D_states_cavgs.md) | Refine conformational states of class-expansion sub-class averages. *For developers.* |

### Reconstruct 3D Workflows

| Program | What it does |
| --- | --- |
| [reconstruct3D](reconstruct3D.md) | 3D reconstruction from oriented particles. |
| [reconstruct3D_wave](reconstruct3D_wave.md) | 3D reconstruction under a wave model of the image. |

### Post-processing

| Program | What it does |
| --- | --- |
| [enhance](enhance.md) | Enhance unprocessed half-maps with local agreement filtering and bounded sharpening. *For developers.* |
| [postprocess](postprocess.md) | Sharpened, low-pass filtered display of a reconstructed state. |
| [postprocess_pdb](postprocess_pdb.md) | Post-process a density map with its B-factor fitted inside a docked atomic-model envelope. *For developers.* |

### Filtering

| Program | What it does |
| --- | --- |
| [dose_filter3D](dose_filter3D.md) | Accumulate a dose series of half-map pairs under a measured attenuation model. |
| [filter](filter.md) | Apply a selected filter to an image stack or volume. |
| [nu_filt3D](nu_filt3D.md) | Apply spatially varying low-pass filtering to a 3D volume. |
| [uniform_filter2D](uniform_filter2D.md) | Filter 2D images using cross-validation. |
| [uniform_filter3D](uniform_filter3D.md) | Apply a uniform Butterworth filter to a 3D volume. |

### General Image Processing

| Program | What it does |
| --- | --- |
| [binarize](binarize.md) | Turn a volume or an image stack into binary masks. |
| [convert](convert.md) | Convert image data between SPIDER and MRC formats. |
| [ctf_correct](ctf_correct.md) | Correct particle CTFs in project. |
| [ctfops](ctfops.md) | Apply a CTF transfer function to an image stack. |
| [normalize](normalize.md) | Normalize an image stack or volume. |
| [scale](scale.md) | Re-scaling MRC and SPIDER stacks and volumes. |
| [split](split.md) | Split a stack into evenly sized substacks. |
| [split_stack](split_stack.md) | Split a project stack into a chosen number of substacks. *For developers.* |
| [stack](stack.md) | Combine image files or stacks into one stack. |
| [stackops](stackops.md) | Edit, filter, transform, or resample an image stack. |

### Masking

| Program | What it does |
| --- | --- |
| [auto_spher_mask](auto_spher_mask.md) | Spherical masking with automatic diameter estimation. *For developers.* |
| [automask](automask.md) | Create an automatic envelope mask for a 3D volume. |
| [automask2D](automask2D.md) | Create an automatic envelope mask for 2D images. |
| [mask](mask.md) | Apply masks to 2D images or 3D volumes. |
| [maskops](maskops.md) | Create an experimental automatic envelope mask for a 3D volume. *For developers.* |

### Orientation Processing

| Program | What it does |
| --- | --- |
| [make_oris](make_oris.md) | Create orientation files with random angles and shifts. *For developers.* |
| [measure_projspace_angres](measure_projspace_angres.md) | Angular resolution of the projection directions of the 3D search. |
| [oriops](oriops.md) | Edit orientations, shifts, states, and related parameters. *For developers.* |
| [oristats](oristats.md) | Statistical analyses of orientations. *For developers.* |
| [vizoris](vizoris.md) | Visualization of orientation distribution. |

### Print Information

| Program | What it does |
| --- | --- |
| [info_image](info_image.md) | Display header metadata for an MRC or SPIDER image file. |
| [info_machine](info_machine.md) | Display the CPU and GPU configuration of this machine. |
| [info_stktab](info_stktab.md) | Display the particle-stack entries listed in a stack-table file. |
| [print_dose_weights](print_dose_weights.md) | Print dose weights used in motion correction. |
| [print_fsc](print_fsc.md) | Print FSC file produced by REFINE3D. |
| [print_magic_boxes](print_magic_boxes.md) | List FFT-efficient image sizes for a requested range. |

### Resolution Estimation

| Program | What it does |
| --- | --- |
| [fsc](fsc.md) | Calculate FSC between the two input volumes. |
| [fsc_area_score](fsc_area_score.md) | Calculate a conical FSC area ratio from two half maps. |

### Simulation

| Program | What it does |
| --- | --- |
| [cif2mrc](cif2mrc.md) | Simulate an MRC density map from PDBx/mmCIF atomic coordinates. |
| [pdb2mrc](pdb2mrc.md) | Simulate an MRC density map from PDB atomic coordinates. |
| [simulate_movie](simulate_movie.md) | Simulate a dose-fractionated electron-microscopy movie. |
| [simulate_noise](simulate_noise.md) | Generate white-noise images or volumes. |
| [simulate_particles](simulate_particles.md) | Simulate single-particle images. |
| [simulate_scattering](simulate_scattering.md) | Simulate wave-scattering cryo-EM images. |

### Validation

| Program | What it does |
| --- | --- |
| [check_refpick](check_refpick.md) | Validation of reference-based picking. *For developers.* |
| [mini_stream](mini_stream.md) | Standalone mini_stream for a quick look. |
| [model_validate](model_validate.md) | Validate an atomic model against an experimental density map. *For developers.* |

### Symmetry

| Program | What it does |
| --- | --- |
| [symaxis_search](symaxis_search.md) | Find the principal symmetry axis of a C1 volume. |
| [symmetrize_map](symmetrize_map.md) | Align a density map and apply the selected point-group symmetry. |
| [symmetry_test](symmetry_test.md) | Identify the most likely point-group symmetry of a C1 density map. |

### Volume Docking

| Program | What it does |
| --- | --- |
| [dock_volpair](dock_volpair.md) | Align and dock two input volumes. |
| [volanalyze](volanalyze.md) | Analyze an emsemble of ab initio volumes. |
| [volcluster](volcluster.md) | Cluster pre-docked volumes by affinity propagation. |

### Volume Processing

| Program | What it does |
| --- | --- |
| [center](center.md) | Center a volume and propagate shifts to particle images. |
| [detect_calpha](detect_calpha.md) | Find candidate alpha-carbon positions with a built-in Buccaneer-style density target. |
| [reproject](reproject.md) | Generate projections from a 3D volume at chosen orientations. |
| [skeletonize](skeletonize.md) | Trace the ridges of a density map. |
| [volops](volops.md) | Edit, filter, transform, or resample a 3D volume. |

### Other Utilities

| Program | What it does |
| --- | --- |
| [cif2pdb](cif2pdb.md) | Convert PDBx/mmCIF atomic coordinates into PDB format. |

### Stream Workflows

| Program | What it does |
| --- | --- |
| [assign_optics](assign_optics.md) | Assign optics groups from microscope metadata. *For developers.* |
| [gen_pickrefs](gen_pickrefs.md) | Do a mini stream to create the opening 2D for generation of picking references. |
| [master](master.md) | Coordinate streaming jobs, metadata, and NICE communication. *For developers.* |
| [opening](opening.md) | Reconstruct up to three initial states from micrographs. *For developers.* |
| [pick_extract](pick_extract.md) | Pick particles and extract images as new microscope data arrive. |
| [pool2D](pool2D.md) | Run streaming 2D analysis as new data arrive. *For developers.* |
| [preproc](preproc.md) | Run streaming preprocessing as new data arrive. *For developers.* |
| [sieve_cavgs](sieve_cavgs.md) | Run 2D particle analysis automatically as new data arrive. |
| [solve3D_stream](solve3D_stream.md) | Run streaming 3D analysis as new data arrive. *For developers.* |

## single_exec

Nanoparticle time series, the SINGLE workflows.

### Time-series Pre-processing

| Program | What it does |
| --- | --- |
| [tseries_import](tseries_import.md) | Add nanoparticle time-series data to a SIMPLE project. |
| [tseries_make_pickavg](tseries_make_pickavg.md) | Align and average early time-series frames for particle identification. |
| [tseries_motion_correct](tseries_motion_correct.md) | Correct anisotropic motion in nanoparticle time-series movies. |
| [tseries_prep4tracking](tseries_prep4tracking.md) | Prepare time-series images and metadata for Nanotation. *For developers.* |
| [tseries_track_particles](tseries_track_particles.md) | Track particle positions through a nanoparticle time series. |

### Trajectory Analysis

| Program | What it does |
| --- | --- |
| [trajectory_denoise](trajectory_denoise.md) | Denoise time-series particle images. |
| [trajectory_extract_substk](trajectory_extract_substk.md) | Extraction of a substack segment of time-series of metallic nanoparticles. |
| [trajectory_graphene_subtr](trajectory_graphene_subtr.md) | Suppress graphene Fourier peaks in nanoparticle time-series images. |
| [trajectory_import](trajectory_import.md) | Import particle-image time-series data for trajectory analysis. |
| [trajectory_make_projavgs](trajectory_make_projavgs.md) | Align & average the first few frames of the time-series. *For developers.* |
| [trajectory_reconstruct3D](trajectory_reconstruct3D.md) | Time windowed 3D reconstruction from oriented particles. *For developers.* |
| [trajectory_solve3D](trajectory_solve3D.md) | De novo time-integrated map of a tracked nanoparticle from its graphene-subtracted frames. |
| [trajectory_swap_stack](trajectory_swap_stack.md) | Substitutes stack into an existing project. *For developers.* |

### 2D Analysis

| Program | What it does |
| --- | --- |
| [analysis2D_nano](analysis2D_nano.md) | Center, size, and cluster nanoparticle images across a time series. |
| [center2D_nano](center2D_nano.md) | Simultaneous 2D alignment and clustering of nanoparticle images. |
| [estimate_diam](estimate_diam.md) | Estimation of a suitable mask diameter for nanoparticle time-series. |
| [refine2D_nano](refine2D_nano.md) | Align and cluster nanoparticle images across a time series. |

### 3D Reconstruction

| Program | What it does |
| --- | --- |
| [autorefine3D_nano](autorefine3D_nano.md) | Automatically refine a metallic nanoparticle structure from particle images. |
| [import_tilt_series](import_tilt_series.md) | Add an atomic electron tomography tilt series and its angles to a SIMPLE project. |
| [refine3D_nano](refine3D_nano.md) | Refine a metallic nanoparticle structure from particle images. |
| [refine_tomo](refine_tomo.md) | Refine the projection poses of an atomic electron tomography tilt series. *For developers.* |
| [solve3D_nano](solve3D_nano.md) | De novo 3D map determination for a nanoparticle data set. |

### Atom Analysis

| Program | What it does |
| --- | --- |
| [atoms_register](atoms_register.md) | Align two nanoparticle maps using their detected atom positions. |
| [atoms_rmsd](atoms_rmsd.md) | Measure coordinate changes in atomic nanoparticle time-series data. |
| [atoms_stats](atoms_stats.md) | Compute radial statistics to assess symmetry in a nanoparticle map. |
| [core_atoms_analysis](core_atoms_analysis.md) | Analysis of results obtianed with trajectory_reconstruct3D and detect_atoms. *For developers.* |
| [crys_score](crys_score.md) | Calculate a crystal-quality score for a nanoparticle density map. |
| [detect_atomic_species](detect_atomic_species.md) | Call the atomic species on the atoms detect_atoms found. |
| [detect_atoms](detect_atoms.md) | Identify atoms and connected regions in an atomic-resolution nanoparticle map. |
| [simulate_nanoparticle](simulate_nanoparticle.md) | Simulate nanoparticle for lattice density. |

### Map Analysis

| Program | What it does |
| --- | --- |
| [conv_atom_denoise](conv_atom_denoise.md) | Denoise atomic-resolution nanoparticle map through atom convolution. *For developers.* |
| [tsegmaps_core_finder](tsegmaps_core_finder.md) | For doing radial averaging of the core of docked 3D time-segment maps of NPs. *For developers.* |

### Validation

| Program | What it does |
| --- | --- |
| [cavgseoproc_nano](cavgseoproc_nano.md) | Analysis of even and odd class averages along nanocrystal time-series. *For developers.* |
| [cavgsproc_nano](cavgsproc_nano.md) | Analysis of class averages along nanocrystal time-series. *For developers.* |
| [ptclsproc_nano](ptclsproc_nano.md) | Analyze radial core and surface changes in nanoparticle class images. *For developers.* |
| [validate_cavgs_vs_model](validate_cavgs_vs_model.md) | Validation of class averages against model projections. *For developers.* |

## simple_viewer

Windows for looking at results and choosing among them.

### Viewer

| Program | What it does |
| --- | --- |
| [pick_positions](pick_positions.md) | Pick initial nanoparticle tracking boxes interactively in an MRC frame. |
| [select2D](select2D.md) | Select class averages interactively and record the selection in the project. |
