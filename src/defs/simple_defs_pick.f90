!@descr: the outcomes of a segmentation pick, which its callers read
module simple_defs_pick
implicit none

! what a segmentation pick found: a constant micrograph, carbon over the whole of it, no component in its binary image,
! no component whose diameter lies in range, picks
integer, parameter :: SEGPICK_EMPTY         = 1
integer, parameter :: SEGPICK_CARBON        = 2
integer, parameter :: SEGPICK_NO_COMPONENT  = 3
integer, parameter :: SEGPICK_NONE_ACCEPTED = 4
integer, parameter :: SEGPICK_PICKS         = 5

end module simple_defs_pick
