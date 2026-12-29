!@descr: ptcl_spectra: the cropped, noise-normalized, unshifted transforms of a pass's particles, kept between passes
! A particle's preparation depends on the pass's shifts, transfer signs and masks only after its Fourier crop. Up to there
! it is kept in host memory, a slot a particle, under what it was made from: the stack, its file and the place in it, the
! noise region, the boxes, the masks and the route. begin says for a new pass which particles are held; its batches put
! the others. With room for more than the pass, those that sit it out stay. A store may keep each particle's spectrum of
! either noise region: one that changes its region is then held as well.
module simple_ptcl_spectra
use, intrinsic :: iso_c_binding,   only: c_float_complex
use, intrinsic :: iso_fortran_env, only: int64
use simple_error,                  only: simple_exception
use simple_image,                  only: image
use simple_string,                 only: string
use simple_syslib,                 only: simple_file_stat
implicit none

public :: ptcl_spectra, ptcl_spectra_key, ptcl_spectra_bytes, ptcl_spectra_fit
public :: SPECTRA_OK, SPECTRA_OVER_BUDGET, SPECTRA_NO_MEMORY
public :: run_all_ptcl_spectra_tests
private
#include "simple_local_flags.inc"

integer, parameter :: SPECTRA_OK = 0, SPECTRA_OVER_BUDGET = 1, SPECTRA_NO_MEMORY = 2
integer, parameter :: STAT_INODE = 2, STAT_BYTES = 8, STAT_MTIME = 10 ! places in a file's status
integer, parameter :: NSTAMP = 3
real,    parameter :: SPREAD = 4.                                     ! slots to spare, in square roots of the particles a pass has

! what every spectrum of a store shares: the particles' and the cropped box, the radii of the two noise masks in
! pixels of the box, whether they are in a device's form (its phase origin and rounding are not the host's) and whether of
! both noise regions
type :: ptcl_spectra_key
    integer :: box = 0, box_crop = 0
    real    :: msk(2)   = 0.
    logical :: l_device = .false.
    logical :: l_both   = .false. ! a slot has the spectra of both noise regions
end type ptcl_spectra_key

type :: ptcl_spectra
    private
    type(ptcl_spectra_key)                :: key
    complex(c_float_complex), allocatable :: spec(:,:,:,:) ! (box_crop/2+1, box_crop, slots, noise regions kept)
    integer,                  allocatable :: ptcl(:)       ! by slot: its particle, 0 where none
    integer,                  allocatable :: stk(:)        ! by slot: the particle's stack
    integer,                  allocatable :: place(:)      ! by slot: its place in that stack
    logical,                  allocatable :: l_region(:)   ! by slot: the second noise mask's region, as the pass announced it
    logical,                  allocatable :: l_put(:)      ! by slot: the spectrum is there
    integer,                  allocatable :: slot_of(:)    ! by particle, to the largest index of the pass
    type(string),             allocatable :: names(:)      ! by stack: its file when last looked at
    integer(int64),           allocatable :: stamp(:,:)    ! by stack: that file's inode, bytes and time; -1 never looked at
    real                                  :: smpd   = 0.   ! the spectra's sampling, as their crop computed it
    integer                               :: nheld  = 0    ! the pass's particles that were there at its start
    integer                               :: nroom  = 0    ! the particles it was made for, the pass's or more
    integer                               :: ndealt = 0    ! the last slot dealt to a particle: none after it was written
  contains
    procedure          :: begin
    procedure          :: slot
    procedure          :: has
    procedure          :: serves
    procedure          :: region
    procedure          :: keeps_both
    procedure          :: put
    procedure          :: get
    procedure          :: put_planes
    procedure          :: get_planes
    procedure          :: held
    procedure          :: room
    procedure          :: bytes
    procedure          :: used_bytes
    procedure          :: exists
    procedure          :: kill
    procedure, private :: look_at_stacks
    procedure, private :: at_region
end type ptcl_spectra

interface
    module subroutine run_all_ptcl_spectra_tests()
    end subroutine run_all_ptcl_spectra_tests
end interface

contains

    ! the slots made for a pass of n particles: a part's count varies from sample to sample by about its square root,
    ! and a store too small for the next one loses everything
    pure integer function slots_for( n )
        integer, intent(in) :: n
        slots_for = n + ceiling(SPREAD * sqrt(real(n)))
    end function slots_for

    ! the bytes of nslots slots at the cropped box, of both noise regions or one, and of the table of particles to index top
    pure integer(int64) function slot_bytes( box_crop, nslots, top, l_both )
        integer, intent(in) :: box_crop, nslots, top
        logical, intent(in) :: l_both
        slot_bytes = merge(2_int64, 1_int64, l_both) * 8_int64 * int(box_crop / 2 + 1, int64) * int(box_crop, int64) * &
            &int(nslots, int64) + 20_int64 * int(nslots, int64) + 4_int64 * int(top, int64)
    end function slot_bytes

    ! the bytes a store made for n particles at the cropped box holds, their indices reaching top; l_both: of both noise
    ! regions (absent: one)
    pure integer(int64) function ptcl_spectra_bytes( box_crop, n, top, l_both )
        integer,           intent(in) :: box_crop, n, top
        logical, optional, intent(in) :: l_both
        logical :: l_two
        l_two = .false.
        if( present(l_both) ) l_two = l_both
        ptcl_spectra_bytes = slot_bytes(box_crop, slots_for(n), top, l_two)
    end function ptcl_spectra_bytes

    ! the most of n particles, their indices reaching top, whose store at the cropped box takes at most budget bytes
    pure integer function ptcl_spectra_fit( box_crop, n, top, budget ) result( nfit )
        integer,        intent(in) :: box_crop, n, top
        integer(int64), intent(in) :: budget
        integer :: lo, mid
        nfit = max(0, n)
        if( nfit < 1 ) return
        if( ptcl_spectra_bytes(box_crop, nfit, top) <= budget ) return
        ! the bytes grow with the count: the last count within the budget
        lo = 0
        do while( nfit - lo > 1 )
            mid = lo + (nfit - lo) / 2
            if( ptcl_spectra_bytes(box_crop, mid, top) <= budget )then
                lo = mid
            else
                nfit = mid
            endif
        end do
        nfit = lo
    end function ptcl_spectra_fit

    ! A pass begins on particles pinds, whose stacks, places in them and noise regions are stk, place and l_region;
    ! names are the files of all stacks. A spectrum stays where all it was made from is what it was; every other
    ! slot is emptied and dealt to the particles that have none. nroom: the particles the passes draw from; where budget
    ! holds them all, a spectrum also stays while its particle sits passes out, until a pass has no other slot. A pass of
    ! the host takes a store in a device's form as it is, and what it puts there gets that form.
    ! SPECTRA_OK, or the store is empty: more than budget bytes, or no memory
    subroutine begin( self, key, pinds, stk, place, l_region, names, budget, status, nroom )
        class(ptcl_spectra),    intent(inout) :: self
        type(ptcl_spectra_key), intent(in)    :: key
        integer,                intent(in)    :: pinds(:), stk(:), place(:)
        logical,                intent(in)    :: l_region(:)
        type(string),           intent(in)    :: names(:)
        integer(int64),         intent(in)    :: budget
        integer,                intent(out)   :: status
        integer, optional,      intent(in)    :: nroom
        logical, allocatable :: l_changed(:)
        integer, allocatable :: at(:)
        integer :: i, k, n, nmost, nslots, nfree, ierr
        logical :: l_same
        n = size(pinds)
        if( n < 1 .or. modulo(key%box_crop, 2) /= 0 ) THROW_HARD('the store takes particles of an even cropped box; begin')
        if( ptcl_spectra_bytes(key%box_crop, n, maxval(pinds), key%l_both) > budget )then
            call self%kill
            status = SPECTRA_OVER_BUDGET
            return
        endif
        l_same = allocated(self%spec) .and. key%box == self%key%box .and. key%box_crop == self%key%box_crop .and. &
            &all(key%msk == self%key%msk) .and. (self%key%l_device .or. .not. key%l_device) .and. &
            &(key%l_both .eqv. self%key%l_both)
        nmost = n
        if( present(nroom) )then
            if( ptcl_spectra_bytes(key%box_crop, max(n, nroom), maxval(pinds), key%l_both) <= budget ) nmost = max(n, nroom)
        endif
        nslots = slots_for(nmost)
        ! too few slots, or many more than are needed: made anew
        if( l_same ) l_same = size(self%ptcl) >= nmost .and. size(self%ptcl) <= slots_for(nslots)
        if( .not. l_same )then
            call self%kill
            allocate(self%spec(key%box_crop/2+1,key%box_crop,nslots,merge(2,1,key%l_both)), stat=ierr)
            if( ierr /= 0 )then
                status = SPECTRA_NO_MEMORY
                return
            endif
            allocate(self%ptcl(nslots), self%stk(nslots), self%place(nslots), source=0)
            allocate(self%l_region(nslots), self%l_put(nslots), source=.false.)
            self%key = key
        endif
        self%nroom = nmost
        call self%look_at_stacks(stk, names, l_changed)
        ! at(p): particle p's place in the pass
        allocate(at(maxval(pinds)), source=0)
        do i = 1, n
            at(pinds(i)) = i
        enddo
        if( allocated(self%slot_of) ) deallocate(self%slot_of)
        allocate(self%slot_of(maxval(pinds)), source=0)
        self%nheld = 0
        do k = 1, size(self%ptcl)
            if( stays(k) )then
                self%slot_of(self%ptcl(k)) = k
                self%l_region(k)           = l_region(at(self%ptcl(k)))
                self%nheld = self%nheld + 1
            else if( .not. waits(k) )then
                self%ptcl(k)  = 0
                self%l_put(k) = .false.
            endif
        enddo
        ! particles that sit the pass out give up their slots only as far as its own need them
        nfree = count(self%ptcl == 0)
        do k = 1, size(self%ptcl)
            if( nfree >= n - self%nheld ) exit
            if( self%ptcl(k) == 0 .or. in_pass(k) ) cycle
            self%ptcl(k)  = 0
            self%l_put(k) = .false.
            nfree         = nfree + 1
        enddo
        k = 0
        do i = 1, n
            if( self%slot_of(pinds(i)) > 0 ) cycle
            do
                k = k + 1
                if( self%ptcl(k) == 0 ) exit
            enddo
            self%ptcl(k)           = pinds(i)
            self%stk(k)            = stk(i)
            self%place(k)          = place(i)
            self%l_region(k)       = l_region(i)
            self%slot_of(pinds(i)) = k
            self%ndealt            = max(self%ndealt, k)
        enddo
        status = SPECTRA_OK

    contains

        ! whether slot k's particle is one of the pass's
        pure logical function in_pass( k )
            integer, intent(in) :: k
            in_pass = .false.
            if( self%ptcl(k) < 1 .or. self%ptcl(k) > size(at) ) return
            in_pass = at(self%ptcl(k)) > 0
        end function in_pass

        ! whether slot k's spectrum is kept for a later pass: there is room, and its stack was not seen to change. The
        ! pass that takes it compares the rest
        pure logical function waits( k )
            integer, intent(in) :: k
            waits = .false.
            if( nmost == n .or. .not. self%l_put(k) .or. in_pass(k) ) return
            if( self%stk(k) > size(l_changed) ) return
            waits = .not. l_changed(self%stk(k))
        end function waits

        ! whether slot k's spectrum is one of the pass's and made from what it would be made from now
        logical function stays( k )
            integer, intent(in) :: k
            integer :: i
            stays = .false.
            if( .not. self%l_put(k) .or. .not. in_pass(k) ) return
            i = at(self%ptcl(k))
            if( self%stk(k) /= stk(i) .or. self%place(k) /= place(i) ) return
            if( .not. self%key%l_both .and. (self%l_region(k) .neqv. l_region(i)) ) return
            stays = .not. l_changed(stk(i))
        end function stays

    end subroutine begin

    ! the files of the pass's stacks looked at: l_changed where one has another name, inode, size or time than when it
    ! was last looked at, or never was, or cannot be looked at; the other stacks wait for a pass that has them
    subroutine look_at_stacks( self, stk, names, l_changed )
        class(ptcl_spectra),  intent(inout) :: self
        integer,              intent(in)    :: stk(:)
        type(string),         intent(in)    :: names(:)
        logical, allocatable, intent(out)   :: l_changed(:)
        integer(int64), allocatable :: status_of_file(:)
        logical,        allocatable :: l_used(:)
        integer(int64) :: now(NSTAMP)
        integer        :: i, ierr
        if( allocated(self%names) )then
            if( size(self%names) /= size(names) ) deallocate(self%names, self%stamp)
        endif
        if( .not. allocated(self%names) )then
            allocate(self%names(size(names)))
            allocate(self%stamp(NSTAMP,size(names)), source=-1_int64)
        endif
        allocate(l_changed(size(names)), source=.false.)
        allocate(l_used(size(names)),    source=.false.)
        do i = 1, size(stk)
            l_used(stk(i)) = .true.
        enddo
        do i = 1, size(names)
            if( .not. l_used(i) ) cycle
            call simple_file_stat(names(i)%to_char(), ierr, status_of_file)
            now          = -1_int64
            l_changed(i) = .true.
            if( ierr == 0 ) now = [status_of_file(STAT_INODE), status_of_file(STAT_BYTES), status_of_file(STAT_MTIME)]
            if( ierr == 0 .and. self%stamp(1,i) >= 0_int64 )then
                l_changed(i) = any(now /= self%stamp(:,i)) .or. names(i)%to_char() /= self%names(i)%to_char()
            endif
            self%stamp(:,i) = now
            self%names(i)   = names(i)
        enddo
    end subroutine look_at_stacks

    ! particle iptcl's slot in the pass, 0 where the pass has no such particle
    pure integer function slot( self, iptcl )
        class(ptcl_spectra), intent(in) :: self
        integer,             intent(in) :: iptcl
        slot = 0
        if( .not. allocated(self%slot_of) ) return
        if( iptcl < 1 .or. iptcl > size(self%slot_of) ) return
        slot = self%slot_of(iptcl)
    end function slot

    ! whether particle iptcl's spectrum is there
    pure logical function has( self, iptcl )
        class(ptcl_spectra), intent(in) :: self
        integer,             intent(in) :: iptcl
        integer :: k
        k   = self%slot(iptcl)
        has = .false.
        if( k > 0 ) has = self%l_put(k)
    end function has

    ! Whether every particle of pinds has a spectrum that the route asking, a device (l_device) or the host, can take:
    ! the host takes either form, a device its own alone
    pure logical function serves( self, pinds, l_device )
        class(ptcl_spectra), intent(in) :: self
        integer,             intent(in) :: pinds(:)
        logical,             intent(in) :: l_device
        integer :: i
        serves = .false.
        if( l_device .and. .not. self%key%l_device ) return
        do i = 1, size(pinds)
            if( .not. self%has(pinds(i)) ) return
        enddo
        serves = .true.
    end function serves

    ! the noise region slot k's particle was announced with
    pure logical function region( self, k )
        class(ptcl_spectra), intent(in) :: self
        integer,             intent(in) :: k
        region = self%l_region(k)
    end function region

    ! whether each slot has the spectra of both noise regions
    pure logical function keeps_both( self )
        class(ptcl_spectra), intent(in) :: self
        keeps_both = self%key%l_both
    end function keeps_both

    ! where spec has slot k's spectrum of the region its particle was announced with
    pure integer function at_region( self, k )
        class(ptcl_spectra), intent(in) :: self
        integer,             intent(in) :: k
        at_region = 1
        if( self%key%l_both ) at_region = merge(2, 1, self%l_region(k))
    end function at_region

    ! Slot k receives img, a transform at the cropped box in the region the pass announced, and in a store of both
    ! regions that of the other one, other. Writes slot k only, so a batch's threads put their particles concurrently;
    ! every image has the same sampling
    subroutine put( self, k, img, other )
        class(ptcl_spectra),    intent(inout) :: self
        integer,                intent(in)    :: k
        class(image),           intent(in)    :: img
        class(image), optional, intent(in)    :: other
        complex(c_float_complex), pointer :: cmat(:,:,:)
        if( present(other) .neqv. self%key%l_both ) THROW_HARD('a spectrum of one noise region for a store of both, or the reverse; put')
        if( .not. img%is_ft() ) THROW_HARD('not a transform; put')
        call img%get_cmat_ptr(cmat)
        self%spec(:,:,k,self%at_region(k)) = cmat(:size(self%spec,1),:size(self%spec,2),1)
        if( self%key%l_device ) call turn_origin(self%spec(:,:,k,self%at_region(k)))
        if( present(other) )then
            if( .not. other%is_ft() ) THROW_HARD('the other region''s is not a transform; put')
            call other%get_cmat_ptr(cmat)
            self%spec(:,:,k,3-self%at_region(k)) = cmat(:size(self%spec,1),:size(self%spec,2),1)
            if( self%key%l_device ) call turn_origin(self%spec(:,:,k,3-self%at_region(k)))
        endif
        self%l_put(k) = .true.
        !$omp atomic write
        self%smpd = img%get_smpd()
    end subroutine put

    ! img, at the cropped box, receives slot k's transform; thread-safe
    subroutine get( self, k, img )
        class(ptcl_spectra), intent(in)    :: self
        integer,             intent(in)    :: k
        class(image),        intent(inout) :: img
        complex(c_float_complex), pointer :: cmat(:,:,:)
        if( .not. self%l_put(k) ) THROW_HARD('the slot holds no spectrum; get')
        call img%get_cmat_ptr(cmat)
        cmat(:size(self%spec,1),:size(self%spec,2),1) = self%spec(:,:,k,self%at_region(k))
        if( self%key%l_device ) call turn_origin(cmat(:size(self%spec,1),:size(self%spec,2),1))
        call img%set_smpd(self%smpd)
        call img%set_ft(.true.)
    end subroutine get

    ! the transform of an even box between the host's form, its phase origin at the box's centre, and a device's, at its
    ! first pixel: the sign alternates with h + k, either way
    pure subroutine turn_origin( plane )
        complex(c_float_complex), intent(inout) :: plane(:,:)
        integer :: h, k
        do k = 1, size(plane,2)
            do h = 1 + modulo(k, 2), size(plane,1), 2
                plane(h,k) = -plane(h,k)
            enddo
        enddo
    end subroutine turn_origin

    ! the pass's particles pinds receive the spectra planes(:,:,i), as a device made them in the regions the pass announced,
    ! and in a store of both regions those of the other one, others(:,:,i)
    subroutine put_planes( self, pinds, planes, others )
        class(ptcl_spectra), intent(inout) :: self
        integer,             intent(in)    :: pinds(:)
        complex,             intent(in)    :: planes(:,:,:)
        complex, optional,   intent(in)    :: others(:,:,:)
        integer :: i, k
        if( present(others) .neqv. self%key%l_both ) THROW_HARD('spectra of one noise region for a store of both, or the reverse; put_planes')
        if( size(planes,1) /= size(self%spec,1) .or. size(planes,2) /= size(self%spec,2) ) &
            &THROW_HARD('planes of another box; put_planes')
        !$omp parallel do default(shared) private(i,k) schedule(static) proc_bind(close)
        do i = 1, size(pinds)
            k = self%slot_of(pinds(i))
            self%spec(:,:,k,self%at_region(k)) = planes(:,:,i)
            if( present(others) ) self%spec(:,:,k,3-self%at_region(k)) = others(:,:,i)
            self%l_put(k) = .true.
        enddo
        !$omp end parallel do
    end subroutine put_planes

    ! planes(:,:,i) receives the spectrum of particle pinds(i), which has one, as a device made it
    subroutine get_planes( self, pinds, planes )
        class(ptcl_spectra), intent(in)    :: self
        integer,             intent(in)    :: pinds(:)
        complex,             intent(inout) :: planes(:,:,:)
        integer :: i, k
        if( .not. self%serves(pinds, .true.) ) THROW_HARD('a particle has no spectrum a device made; get_planes')
        !$omp parallel do default(shared) private(i,k) schedule(static) proc_bind(close)
        do i = 1, size(pinds)
            k = self%slot_of(pinds(i))
            planes(:,:,i) = self%spec(:,:,k,self%at_region(k))
        enddo
        !$omp end parallel do
    end subroutine get_planes

    ! the pass's particles whose spectra were there when it began
    integer function held( self )
        class(ptcl_spectra), intent(in) :: self
        held = self%nheld
    end function held

    ! the particles the store has room for: the pass's, or all that the passes draw from
    pure integer function room( self )
        class(ptcl_spectra), intent(in) :: self
        room = self%nroom
    end function room

    integer(int64) function bytes( self )
        class(ptcl_spectra), intent(in) :: self
        bytes = 0_int64
        if( allocated(self%spec) ) bytes = slot_bytes(self%key%box_crop, size(self%ptcl), size(self%slot_of), &
            &self%key%l_both)
    end function bytes

    ! the bytes of the slots that were ever dealt: memory allocated and never written is not yet the process's
    integer(int64) function used_bytes( self )
        class(ptcl_spectra), intent(in) :: self
        used_bytes = 0_int64
        if( allocated(self%spec) ) used_bytes = slot_bytes(self%key%box_crop, self%ndealt, size(self%slot_of), self%key%l_both)
    end function used_bytes

    logical function exists( self )
        class(ptcl_spectra), intent(in) :: self
        exists = allocated(self%spec)
    end function exists

    subroutine kill( self )
        class(ptcl_spectra), intent(inout) :: self
        type(ptcl_spectra_key) :: none
        if( allocated(self%spec)     ) deallocate(self%spec)
        if( allocated(self%ptcl)     ) deallocate(self%ptcl)
        if( allocated(self%stk)      ) deallocate(self%stk)
        if( allocated(self%place)    ) deallocate(self%place)
        if( allocated(self%l_region) ) deallocate(self%l_region)
        if( allocated(self%l_put)    ) deallocate(self%l_put)
        if( allocated(self%slot_of)  ) deallocate(self%slot_of)
        if( allocated(self%names) )then
            call self%names(:)%kill
            deallocate(self%names)
        endif
        if( allocated(self%stamp) ) deallocate(self%stamp)
        self%key    = none
        self%smpd   = 0.
        self%nheld  = 0
        self%nroom  = 0
        self%ndealt = 0
    end subroutine kill

end module simple_ptcl_spectra
