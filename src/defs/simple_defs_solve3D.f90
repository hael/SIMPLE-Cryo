!@descr: file names and constants of the solve3D workflows (solve3D_cavgs, the stage-1 starts)
module simple_defs_solve3D
implicit none

! Native final particle products; suffixes follow FINAL_STATE_FBODY and the state number.
character(len=*), parameter :: FINAL_FSC_SUFFIX             = '_fsc.tsv'
character(len=*), parameter :: FINAL_MASK_SUFFIX            = '_mask.mrc'
real,             parameter :: FINAL_AUTO_BFAC_MAX_CUTOFF_A = 5.  ! no automatic B at a cutoff this coarse or coarser
real,             parameter :: FINAL_AUTO_BFAC_FRACTION     = 0.5 ! fraction of the fitted B applied to the final display
! a class-average final's resolution document (FINAL_RESOLUTION_FBODY//'_STATE'//NN); a particle final writes none
character(len=*), parameter :: FINAL_RESOLUTION_FBODY       = 'RESOLUTION_FINAL'
! fewest PCG iterations of a final's cold solve
integer,          parameter :: FINAL_REC_MAXITS_FLOOR       = 5

! First stage of the state neighborhood (solve3D_neigh_stage): of one state, of class averages and of the discrete search,
! and of several states' particles whose views are solved continuously, on their one small bank in place of 2500 directions
integer, parameter :: PROB_NEIGH_REFINE_STAGE = 6
integer, parameter :: MULTI_VIEW_REFINE_STAGE = 5

! solve3D_cavgs
character(len=*), parameter :: INI3D_STAGE_SUFFIX       = '_ini3D'
character(len=*), parameter :: CAVGS_SIGMA2_STATE_FNAME = 'solve3D_cavgs_sigma2_state.bin'

! stage-1 starts (nstarts > 1): their directories, report and the bounds of their worth
integer,          parameter :: STARTS_DEFAULT      = 3              ! one state starting from noise
integer,          parameter :: STARTS_MAX          = 5              ! largest number of stage-1 starts
character(len=*), parameter :: STARTS_DIR_BODY     = 'stage1_start' ! body of the starts' directories, start k's ending in k
character(len=*), parameter :: STARTS_REPORT_FNAME = 'stage1_starts.txt'
real,             parameter :: STARTS_WORTH_MIN    = 1.e-3          ! the reference start's worth is at least this
real,             parameter :: STARTS_WORTH_MAX    = 0.99           ! a start's worth is at most this
real,             parameter :: STARTS_NOISE        = 3.             ! standard deviations of chance taken off a pair's agreement

end module simple_defs_solve3D
