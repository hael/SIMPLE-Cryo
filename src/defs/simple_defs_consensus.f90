!@descr: particle consensus fit controls and plain observation, frame and result records
module simple_defs_consensus
use, intrinsic :: iso_fortran_env, only: int64
use simple_defs,                   only: dp, dpi
implicit none

integer,           parameter :: MAX_EXACT_STATES = 8, MIN_COMMON = 6, MAX_SWEEPS = 40
integer,           parameter :: POSE_ACCEPTED = 1, POSE_OBSERVED = 2, POSE_UNCERTAIN = 3, POSE_SEED = 4, POSE_RETAINED = 5
real(dp),          parameter :: RADIUS_ANGLE = dpi/18, RADIUS_PIXELS = 2._dp, SIGMA_PIXELS = 0.25_dp, MAX_SHIFT_SE = 1._dp
real(dp),          parameter :: REPORT_OUTLIER_DEG = 10._dp
real(dp),          parameter :: FRAME_MARGIN = dpi/180, MAX_FRAME_ANGLE = dpi/6, RANDOM_FRAME_PROB = 0.05_dp
integer,           parameter :: MAX_FRAME_CANDIDATES = 1000 ! rows whose relative rotation is tried as the common one
integer,           parameter :: LABEL_OVERLAP_FACTOR = 10, CLASS_MAJORITY_FACTOR = 2
real(dp),          parameter :: MATCH_TOL = 1.e-7_dp, RANK_TOL = 1.e-7_dp, NULL_TOL = 1.e-6_dp, MATE_CAP = 0.45_dp
real(dp),          parameter :: ROT_TOL = 1.e-5_dp, ORIGIN_TOL = 1.e-3_dp, MEDOID_TIE_DEG = 1.e-5_dp, SAMPLING_TOL = 1.e-5_dp
real(dp),          parameter :: MIN_RESULTANT = 1.e-9_dp, AXIS_TOL = 1.e-10_dp, QR_TOL = 1.e-16_dp, UNCERTAIN_COST = 1.e9_dp
real(dp),          parameter :: ID_ROT(3,3)                     = reshape([1,0,0,0,1,0,0,0,1],[3,3])
character(len=*),  parameter :: COVERAGE_2D                     = 'consensus2D'
character(len=*),  parameter :: DEFAULT_CONSENSUS               = 'joint'
! The supported 3D poses of a consensus, kept as text beside or apart from its project
character(len=*),  parameter :: CONSENSUS_REFERENCE_FNAME       = 'consensus_reference.txt'
character(len=*),  parameter :: CONSENSUS_AGREEMENT_FNAME       = 'consensus_agreement.csv'
character(len=*),  parameter :: CONSENSUS_AGREEMENT_PTCLS_FNAME = 'consensus_agreement_particles.csv'
integer,           parameter :: CONSENSUS_REFERENCE_FORMAT      = 1
! The dataset package of a 3D consensus (package_dir). Its project names its files under ROOT/<folder name>, a
! path that exists nowhere, so that update_project relocates it to wherever the folder is
character(len=*),  parameter :: CONSENSUS_PACKAGE_ROOT          = '/simple_dataset_package'
character(len=*),  parameter :: CONSENSUS_PACKAGE_STK_FNAME     = 'particles.mrcs'
character(len=*),  parameter :: CONSENSUS_PACKAGE_README_FNAME  = 'README.txt'
! the folder of the particle final made of the consensus poses, its files under SIMPLE's names, which its record binds
character(len=*),  parameter :: CONSENSUS_PACKAGE_MAP_DIR       = 'ground_truth'
! Each reference row with a measured pose: scored, without a candidate pose, in another state or rejected
integer,           parameter :: COMPARE_SCORED = 1, COMPARE_UNMEASURED = 2, COMPARE_RELABELLED = 3, COMPARE_REJECTED = 4
character(len=10), parameter :: COMPARE_OUTCOMES(4) = [character(len=10) :: 'scored', 'unmeasured', 'relabelled', 'rejected']

type :: pose_observation
    real(dp) :: r(3,3) = ID_ROT, xy(2) = 0
    integer  :: frame = 0
    logical  :: valid = .false.
end type
type :: consensus_frame
    real(dp) :: q(3,3) = ID_ROT, score(0:1) = 0
    integer  :: hand = 0, common = 0, project = 0, raw = 0
end type
type :: consensus_result
    real(dp) :: r(3,3) = ID_ROT, xy(2) = 0, se = -1, angle = 0, spread = 0
    integer  :: support = 0, status = POSE_SEED, source = 0
end type

type :: consensus_problem
    type(pose_observation), allocatable :: obs(:,:)
    integer,                allocatable :: rows(:)
    logical,                allocatable :: tied(:)
    integer(int64)                      :: seed   = 0_int64
    integer                             :: half   = 0
    logical                             :: planar = .false.
end type
type :: origin_solution
    real(dp), allocatable :: offsets(:,:), inv(:,:), nullspace(:,:)
    integer               :: rank = 0
end type
type :: consensus_fit
    type(consensus_frame),  allocatable :: frames(:)
    type(consensus_result), allocatable :: poses(:)
    type(origin_solution)               :: origins
    integer                             :: sweeps = 0, changed = 0
end type
type :: angular_spread
    integer  :: nposes = 0, npairs = 0, worst(2) = 0
    real(dp) :: mean = -1, rms = -1, maximum = -1
end type
type :: angle_summary
    integer  :: n = 0, n_gt_10 = 0
    real(dp) :: mean = -1, median = -1, rms = -1, p95 = -1, maximum = -1
end type
type :: orientation_comparison
    type(angle_summary)                :: summary
    type(consensus_frame), allocatable :: frames(:,:)
    integer,               allocatable :: state_map(:),outcome(:)
    real(dp),              allocatable :: angles(:)
end type
type :: comparison_report
    type(angular_spread), allocatable :: spreads(:)
    integer,              allocatable :: order(:)
    real(dp),             allocatable :: scores(:),angles(:,:),fitted(:,:)
    integer                           :: medoid = 0, ncommon = 0
end type
end module simple_defs_consensus
