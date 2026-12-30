!@descr: constants that the modules of motion correction share
module simple_defs_motion
use, intrinsic :: iso_fortran_env, only: int64
implicit none

! what one batch of a movie may take in bytes: the native frames reduced together with their spectra, and the
! rows of the patches aligned together
integer(int64), parameter :: MOTION_BATCH_BYTES = 4294967296_int64

end module simple_defs_motion
