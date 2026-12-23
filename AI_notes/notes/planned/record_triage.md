# The completed notes, shrunk to their records

Status, 2026-12-21: proposed, for the maintainer's approval of the lists below. Rule: the documentation policy's
section "Value beyond the code" (`scripts/house/documentation_policy.md`, written the same day, with `.ignore`). Base:
`3fbaad2c6` and the working tree of 2026-12-21. Nothing is deleted or shrunk before the approval.

## 1. Why

`AI_notes/notes/completed/` holds 246 notes and about 1.52 million words. Nothing of it loads by itself (the
`CLAUDE.md` files import `AGENTS.md`, the skills and the house policies), but agents reach it through links (from
policies 49, skills 13, guides 4) and through searches, and a note is never rewritten after it closes, so its text
drifts from the code. A quarter of the words (377,000) are Progress journals; reports, the part later work reuses,
are 11 % (166,000).

## 2. What a record keeps

A shrunk note keeps, in this order: its status line (what happened, when, the commits that carry it); one paragraph
of why; the decisions and rulings as written, with their numbers (later notes cite them by number); what was rejected
or measured out and the mechanism; the measured outcome where no report exists; and a last line naming the commit
whose tree holds the full text (`git show <commit>:<path>`). It drops the phases, file tables, acceptance sections,
command lists, the Progress journal and every paragraph that describes code now in the tree. A report beside a plan
stays as it is; the plan keeps only what the report does not.

## 3. The lists

Classified from each note's status line, size, Progress share, sibling report and links, with the uncertain heads
read; not every note was read in full. Before deleting, the executing session reads the note: a decision,
measurement or negative result found there turns the deletion into a shrink.

| Group | Notes | Words | Links from living pages |
| --- | ---: | ---: | ---: |
| Keep: reports | 57 | 166,122 | 12 |
| Keep: records | 19 | 92,827 | 13 |
| Promote to a policy, then delete | 5 | 12,365 | 4 |
| Shrink | 80 | 1,012,510 (to about 120,000) | 76 |
| Delete | 85 | 236,440 | 12 |

About 420,000 words remain (27 %).

**Keep, records (19).** Measurements, mechanisms and negative results the code cannot show: `aet_codes_and_simple`,
`atomicity_prior_methods`, `cartesian_cc_block`, `cartesian_scale_invariance`, `class_average_bootstrap_retired`,
`class_student_vs_reference_matching`, `cls_expansion_kernel_preimages`, `cont_kb_gather_performance`,
`continuous_inplane_rotation_polar`, `flex_pca_vcrnapol_cpu_baseline`, `float32_precision_diagnosis`, `native_posix`,
`nu_evidence_local_sharpening`, `pcg_decision_log`, `pcg_priors_history`, `pcg_sparse_sampling_fix`,
`polar_refinement_loop_isolation`, `species_agnostic_atom_detection`, `supporting/polar_kernel_codegen_x86_candidates`.

**Keep, reports (57).** Every `*_report.md`, and `blackwell_porf_solve3D_bench_report.md`.

**Promote (5).** Each states a current contract in a closed note: `flex_tree_workflow` (to a flex tree policy;
Afan's), `test_review_record` (to `AI_notes/specification/`, beside the test inventory it completes),
`reference_picker_flcf_plan`, `sigma2_anchor_anneal_2D` and `matching_band_contract_and_test` (into their area's
policy).

**Shrink, plans with a report (50).** `agent_friendly_code`, `atomic_density_model`, `batch_threaded_plane_insertion`,
`cavg_cnn_fortran_inference`, `class_student_raw_picks`, `cont_cc_residual_kernel`, `envfsc_mask_corrected_fsc`,
`final_delivery_postprocessing`, `float32_kernels_and_pcg_precond`, `ghostbuster_operators`, `global_sigma2_only`,
`identical_speed_run`, `inpl_quadrature_insertion_2D`, `inpl_quadrature_insertion_3D`,
`learned_pose_state_assignment`, `mlx_backend_tile_pipeline`, `multistate_posterior_state_draw`,
`multistate_stage3_diagnosis`, `nano_cavgs_rejection`, `nano_pipeline_pt`, `particle_io_few_particle_stacks`,
`particle_sieving_2`, `pcg_batch_accumulation`, `pcg_only_reconstruction`, `pcg_worker_accumulation`,
`polar_kernel_codegen`, `polar_matching_layout_bench`, `polar_shift_rows_and_patch`, `pose_cont_refactoring`,
`pose_student_physical_raw_picks`, `pose_student_training_speed`, `prob_align_batch_pipeline`, `prob_search_speedup`,
`prob_state_retirement_flex_split`, `prob_table_matrix_scoring`, `qsys_resident_lanes`, `refine3D_state_sweep`,
`refine3D_states_cont_view_validation`, `resident_volume_assembly`, `resources_subsystem`, `speed2D_run`,
`speed2d3d_run`, `star_origins_and_wave_simulate_run`, `structure2D_and_project_owner`, `student_inplane_posterior`,
`student_predict_parts`, `test_suite_truth_and_robustness`, `trailing_reconstruction_without_halfmap_blend`,
`trajectory_solve3D`, `view_balanced_fractional_sampling_refactoring`.

**Shrink, records without a report (30).** Their decisions, measurements and negative results stay:
`abinitio3D_addon_mode_proposal`, `center_ptcls`, `class_student_2D`, `cont_lm_acceleration`,
`drop_legacy_box_division`, `flex_cls_expansion_2026_10_01`, `flex_on_simple_machinery_completed`,
`fsc_phase_randomization_transfer_plan`, `hardware_resource_planning_completed`, `learned_pose_state_assignment_review`,
`mlx_backend_reprojection`, `mlx_fortran_division_of_work`, `multistate_ab_initio_recovery`,
`multistate_speed_run_completed`, `nu_euclidean_loss`, `polar_shift_search`, `polar_shift_search_dynamic_centring`,
`polar_shift_search_review`, `pose_marginalization`, `refine3d_local_cartesian_priors_done`,
`single_state_speed_week_completed`, `solve3D_small_membrane_regression`, `species_discovery_completed`,
`speed_architecture_proposals`, `star_origins_angstrom`, `stream_refactor`, `trajectory_denoise_flex`,
`unified_postprocessing`, `uniform_test_environment_refactoring`, `wave_simulate_speed`.

**Delete (85).** Nothing is left once the work is in the code, a policy or a report:

- *Implementation and refactoring descriptions now in the code (25):* `abinitio2D_seeded_restart`,
  `canonical_sigma2_state_refactoring`, `class_average_and_reconstruct3d_partials_refactoring`, `cmake_env`,
  `euclid_build_new_policy`, `external_reference_cc_pose_initialization`, `final_reconstruction_supports`,
  `flex_pca_envelope_support`, `heterogeneity_analysis_ui_and_algorithm_docs_refactoring`,
  `image_rmat_padding_encapsulation`, `polar_shift_search_performance_refactoring`,
  `pose_cont_refactor_aftermath_issues_completed`, `probabilistic_alignment_table_peak_memory_refactoring_completed`,
  `qsys_scheduler_completion_bug_report_completed`, `refine3D_states_cavgs`, `refine3d_local_workflow`,
  `refine3d_state_and_reference_workflow_refactor`, `remove_build_glob`, `remove_params_glob`, `remove_pftc_glob`,
  `retire_reconstructor_eo_module`, `single_pcg_integration_completed`, `solve3D_chunks_completed`,
  `solve3D_stage1_starts`, `ui_category_membership_tidying`.
- *Descriptions of a program or test, which belong to `docs/reference/` or the test registry (9):* `calpha_finder`,
  `halfmap_enhancement`, `micrograph_subset_selection`, `multistate_assignment_gate`, `pick_positions_viewer`,
  `polar_pft_range_policy_2026-03-19`, `project_data_relocation`, `single_workflow_alloy`, `solve3D_gold_standard`.
- *Plans superseded or carried by a policy (23):* `atom_bfactor_model`, `continuous_3D_pose_end_polishing_history_and_handoff`,
  `continuous_3D_pose_end_polishing_scientific_review`, `continuous_3D_pose_end_polishing_validation_evidence`,
  `continuous_3D_refinement_on_pcg_operator`, `continuous_inplane_refine3D_transfer_plan`,
  `continuous_inplane_rotation_development_plan`, `flex_pca_architecture_audit_and_refactoring_plan_2026_09_18_completed`,
  `flex_refactoring_plan_2026_10_06`, `ghostbuster_scattering_simulator`, `gui_refactor_plan_2026-10-06`,
  `nu_refine_ml_estimator_competition`, `pcg_backend_overview` (a present-tense overview of 2026-09-10, stale since the
  PCG-only change), `phase_plate_support_reintroduction_plan`, `pool2D_encapsulation_plan_2026-10-06`,
  `preserving_legacy_inplane_path`, `refine_tomo`, `select2D`, `solve2D_chunks_move_plan_2026-10-06`,
  `solve3D_pyramid_plan_2026-10-15`, `stream_3D_first_run_plan_2026-10-07`, `stream_3D_snapshots_plan_2026-10-06`,
  `stream_p07_state_assignment_plan_2026-10-13`.
- *Handovers, closeouts and status pages (9):* `blas_openmp_policy`, `hardware_resource_planning_validation_closeout`,
  `phase5_workflow_gates_and_nightly_runner_handover`, `pose_cont_refactor_aftermath_validation_closeout`,
  `probabilistic_alignment_table_peak_memory_validation_closeout`, `single_area_tests_handover`,
  `single_state_speed_week_closeout`, `species_discovery_status`, `stream_area_tests_handover`.
- *Reviews, audits and inventories whose outcome is in the code (19), deleted only where no finding was declined
  with a reason:* `comment_novel_inventory_2026-09-30` and its `_drafts`, `dead_code_inventory_2026-11-02`,
  `identical_speed_run_review`, `mlx_polar_matching_followup_8a9cb7f0`, the seven files of `policy_set_audit_2026-10-21/`,
  `release4_legacy_cleanup_inventory`, `stream_area_review_2026-09-30`, `stream_area_review_2026-10-02`,
  `stream_area_review_2026-10-05`, `stream_fix_plan_2026-10-05`, `stream_followup_plan_2026-10-05`,
  `testing_standards_assessment`.

Living pages that link a note to be deleted, and are rewritten to the policy or the code in the same change:
`policies/2D/solve2D_policy.md` (2), `policies/3D/reconstruct3D_policy.md`, `policies/3D/refine3D_local_policy.md`,
`policies/heterogeneity/refine3D_states_cavgs_policy.md`, `policies/stream/README.md`,
`policies/stream/stream_3D_ingestion_policy.md`, the skills `simple-modern-fortran`, `simple-main-image` (two files) and
`simple-main-pftc`, and `src/main/flex/README.md`.

## 4. How it is carried out

One session after the approval, in four commits that each pass `scripts/check_tree.sh`:

1. Delete the 85 (each read first; a find moves it to the shrink list) and rewrite every reference to them: living
   pages to the policy or the code, notes to the commit of the deleted note, index rows of `notes/README.md` removed.
2. Promote the 5: the contract into its policy (the flex tree's only with Afan's agreement), then the note deleted as
   in step 1.
3. Shrink the 80 to section 2's record; each keeps a last line with the commit that holds its full text.
4. Add the house check `record_refs`: a living page (the policy's list) neither links nor names a file of
   `AI_notes/notes/completed/` or `AI_notes/notes/rejected/`, and a code comment or script docstring names no note at
   all; with its plants. Every link counted in section 3's table is rewritten in steps 1 to 3 or here, so the check
   passes when it lands.

Not in this note, each the next triage on the same rule: `notes/rejected/` (40 notes, 168,000 words; their purpose is
the record, so most shrink); delivered work still in `notes/planned/` (for example `mlx_backend_polar_matching.md`
and `gpu_particle_flow.md`, both delivered), which moves to `completed/` as a record; the 564-line
`policies/mlx_backend_policy.md`, which holds history and measurements a policy should not.

## Progress

(one entry per step, written by the session)
