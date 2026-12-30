!@descr: flex_pca plane store: the prepared particle planes a run holds between its passes, and its disk-cache session
! The fit and the embedding read a plane inside its band and one interpolation tap beyond it. The store holds that
! window of every selected particle, as prepared, and fetches it into a full plane that is zero elsewhere. It holds the
! whole selection or none of it. A distributed run's parts write their windows as part files in its first round; later
! rounds and the master's embedding read them back, and the master deletes them.
module simple_flex_pca_planes
use, intrinsic :: iso_fortran_env, only: int64
use simple_core_module_api,        only: dp, del_file, fclose, file_exists, fopen, fplane_type, logfhandle, OSMPL_PAD_FAC, &
    &simple_exception, simple_rename, string, tic, timer_int_kind, toc
use simple_builder,                only: builder
use simple_image,                  only: image
use simple_parameters,             only: parameters
use simple_flex_pca_plane_cache,   only: flex_pca_plane_cache
implicit none
private
#include "simple_local_flags.inc"

public :: flex_plane_store, plane_bytes, plane_window_bytes, plane_preparation_key

! values a sample: the observation, the forward transfer (complex both) and the squared transfer
integer, parameter :: NVALUES      = 5
! the interpolation tap beyond the band's outermost sample
integer, parameter :: NTAPS_BEYOND = 1
! a part file: these integers, the constants of the origin shift, the particle rows and their windows
integer, parameter :: PLANES_MAGIC = 1346850118, NHEAD = 20

type :: flex_plane_store
    private
    type(flex_pca_plane_cache), allocatable :: cache
    type(fplane_type)                       :: geometry               ! the limits every plane shares, without samples
    real,                       allocatable :: window(:,:,:)          ! (value, sample, slot)
    integer,                    allocatable :: slot(:)                ! by project row, 0 for a row not selected
    integer,                    allocatable :: rows(:)                ! the selected project rows, ascending, by slot
    logical,                    allocatable :: here(:)                ! by slot
    integer(int64)                          :: key          = 0_int64 ! what the planes were prepared from
    integer(int64)                          :: room         = 0_int64 ! the bytes the windows may take
    integer                                 :: lims(4)      = 0       ! a plane's bounds: h, k
    integer                                 :: wlims(4)     = 0       ! the window's bounds: h, k
    logical                                 :: l_on         = .false.
    logical                                 :: l_cached_key = .false. ! the read path the held planes came from
    integer                                 :: nserved      = 0       ! batches served from the store
    integer                                 :: nprepped     = 0       ! batches read and prepared
    integer                                 :: nptcls_prep  = 0       ! particles read and prepared
  contains
    procedure, public :: ensure_cache      => plane_store_ensure_cache
    procedure, public :: adopt_cache       => plane_store_adopt_cache
    procedure, public :: cache_in_use      => plane_store_cache_in_use
    procedure, public :: read_cache_batch  => plane_store_read_cache_batch
    procedure, public :: fill_cached_image => plane_store_fill_cached_image
    procedure, public :: enable            => plane_store_enable
    procedure, public :: fetch             => plane_store_fetch
    procedure, public :: store             => plane_store_store
    procedure, public :: is_complete       => plane_store_is_complete
    procedure, public :: window_area       => plane_store_window_area
    procedure, public :: write_part        => plane_store_write_part
    procedure, public :: read_part         => plane_store_read_part
    procedure, public :: write_bench
    procedure, public :: kill              => plane_store_kill
    procedure, public :: release           => plane_store_release
    procedure, private :: set_geometry
    procedure, private :: drop_windows
end type flex_plane_store

contains

    subroutine plane_store_ensure_cache( self, params, build, pinds, nptcls )
        class(flex_plane_store), intent(inout) :: self
        class(parameters),       intent(inout) :: params
        class(builder),          intent(inout) :: build
        integer,                 intent(in)    :: pinds(:), nptcls
        if( .not. allocated(self%cache) ) allocate(self%cache)
        call self%cache%ensure(params, build, pinds, nptcls)
    end subroutine plane_store_ensure_cache

    subroutine plane_store_adopt_cache( self, params, build, pinds, nptcls )
        class(flex_plane_store), intent(inout) :: self
        class(parameters),       intent(in)    :: params
        class(builder),          intent(inout) :: build
        integer,                 intent(in)    :: pinds(:), nptcls
        if( .not. allocated(self%cache) ) allocate(self%cache)
        call self%cache%adopt(params, build, pinds, nptcls)
    end subroutine plane_store_adopt_cache

    logical function plane_store_cache_in_use( self )
        class(flex_plane_store), intent(in) :: self
        plane_store_cache_in_use = .false.
        if( allocated(self%cache) ) plane_store_cache_in_use = self%cache%available()
    end function plane_store_cache_in_use

    subroutine plane_store_read_cache_batch( self, params, n, pinds, batchlims )
        class(flex_plane_store), intent(inout) :: self
        class(parameters),       intent(in)    :: params
        integer,                 intent(in)    :: n, pinds(n), batchlims(2)
        if( .not. allocated(self%cache) ) THROW_HARD('plane cache read requested before cache initialization')
        call self%cache%read_batch(params, n, pinds, batchlims)
    end subroutine plane_store_read_cache_batch

    subroutine plane_store_fill_cached_image( self, i, img )
        class(flex_plane_store), intent(in)    :: self
        integer,                 intent(in)    :: i
        class(image),            intent(inout) :: img
        if( .not. allocated(self%cache) ) THROW_HARD('plane cache fill requested before cache initialization')
        call self%cache%fill(i, img)
    end subroutine plane_store_fill_cached_image

    ! Hold the planes of the ascending rows pinds of a project of nrows, in at most room bytes. The windows are allocated
    ! at the first batch, whose planes give their size; key says what the planes are prepared from (plane_preparation_key)
    subroutine plane_store_enable( self, nrows, pinds, key, room )
        class(flex_plane_store), intent(inout) :: self
        integer,                 intent(in)    :: nrows, pinds(:)
        integer(int64),          intent(in)    :: key, room
        integer :: i
        if( self%l_on .or. room < 1_int64 .or. size(pinds) < 1 ) return
        allocate(self%slot(nrows), source=0)
        allocate(self%here(size(pinds)), source=.false.)
        self%rows = pinds
        do i = 1, size(pinds)
            if( i > 1 )then
                if( pinds(i) <= pinds(i-1) ) THROW_HARD('the plane store needs ascending particle rows')
            endif
            self%slot(pinds(i)) = i
        end do
        self%l_cached_key = self%cache_in_use()
        self%key          = key
        self%room         = room
        self%l_on         = .true.
    end subroutine plane_store_enable

    ! The selected rows' windows into the planes fpls when the whole batch is held. A plane that was not
    ! allocated at the shared bounds is made there; every sample outside the window is zero
    subroutine plane_store_fetch( self, rows, fpls, cached, found, sec_read )
        class(flex_plane_store), intent(inout) :: self
        integer,                 intent(in)    :: rows(:)
        type(fplane_type),       intent(inout) :: fpls(:)
        logical,                 intent(in)    :: cached
        logical,                 intent(out)   :: found
        real(dp), optional,      intent(inout) :: sec_read
        integer(timer_int_kind) :: t
        integer                 :: i
        found = .false.
        if( .not. self%l_on ) return
        if( cached .neqv. self%l_cached_key ) &
            &THROW_HARD('the held planes were prepared from a different read path than requested')
        if( .not. allocated(self%window) ) return
        do i = 1, size(rows)
            if( self%slot(rows(i)) == 0 ) return
            if( .not. self%here(self%slot(rows(i))) ) return
        end do
        t = tic()
        !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
        do i = 1, size(rows)
            call open_window(self%geometry, self%lims, self%wlims, self%window(:,:,self%slot(rows(i))), fpls(i))
        end do
        !$omp end parallel do
        if( present(sec_read) ) sec_read = sec_read + toc(t)
        self%nserved = self%nserved + 1
        found = .true.
    end subroutine plane_store_fetch

    ! the windows of a batch's freshly prepared planes
    subroutine plane_store_store( self, rows, fpls )
        class(flex_plane_store), intent(inout) :: self
        integer,                 intent(in)    :: rows(:)
        type(fplane_type),       intent(in)    :: fpls(:)
        integer :: i
        self%nprepped    = self%nprepped + 1
        self%nptcls_prep = self%nptcls_prep + size(rows)
        if( .not. self%l_on .or. size(rows) < 1 ) return
        if( .not. allocated(self%window) ) call self%set_geometry(fpls(1))
        if( .not. self%l_on ) return
        do i = 1, size(rows)
            if( self%slot(rows(i)) == 0 ) THROW_HARD('a prepared particle is not in the plane store''s selection')
            if( .not. allocated(fpls(i)%transfer_plane) ) THROW_HARD('the plane store holds observation-model planes')
            if( fpls(i)%nyq /= self%geometry%nyq .or. any(fpls(i)%frlims /= self%geometry%frlims) ) &
                &THROW_HARD('the planes of one selection differ in their limits')
        end do
        !$omp parallel do default(shared) private(i) schedule(static) proc_bind(close)
        do i = 1, size(rows)
            call pack_window(fpls(i), self%wlims, self%window(:,:,self%slot(rows(i))))
            self%here(self%slot(rows(i))) = .true.
        end do
        !$omp end parallel do
    end subroutine plane_store_store

    ! The shared limits from a plane and the windows' memory; the store turns itself off where they do not fit
    subroutine set_geometry( self, fpl )
        class(flex_plane_store), intent(inout) :: self
        type(fplane_type),       intent(in)    :: fpl
        integer(int64) :: need
        integer        :: edge, area, status
        self%geometry%frlims  = fpl%frlims
        self%geometry%shconst = fpl%shconst
        self%geometry%nyq     = fpl%nyq
        self%lims = [lbound(fpl%cmplx_plane,1), ubound(fpl%cmplx_plane,1), lbound(fpl%cmplx_plane,2), ubound(fpl%cmplx_plane,2)]
        self%wlims = self%lims
        ! a plane without a limit of its own is held whole
        if( fpl%nyq > 0 )then
            edge       = fpl%nyq/OSMPL_PAD_FAC + NTAPS_BEYOND
            self%wlims = [max(self%lims(1),-edge), min(self%lims(2),edge), max(self%lims(3),-edge), min(self%lims(4),edge)]
        endif
        area = (self%wlims(2)-self%wlims(1)+1)*(self%wlims(4)-self%wlims(3)+1)
        need = plane_window_bytes(area, size(self%rows))
        status = 0
        if( need <= self%room ) allocate(self%window(NVALUES,area,size(self%rows)), stat=status)
        if( need > self%room .or. status /= 0 )then
            write(logfhandle,'(A,F0.2,A,F0.2,A)') '>>> FLEX_PCA HELD PLANES OFF: ', real(need,dp)/1.d9, &
                &' GB needed, ', real(self%room,dp)/1.d9, ' GB available; every pass prepares its planes'
            call self%drop_windows
        else
            write(logfhandle,'(A,I0,A,F0.2,A)') '>>> FLEX_PCA HELD PLANES ON: ', size(self%rows), ' particles, ', &
                &real(need,dp)/1.d9, ' GB'
        endif
        call flush(logfhandle)
    end subroutine set_geometry

    ! every selected row's window is held
    logical function plane_store_is_complete( self )
        class(flex_plane_store), intent(in) :: self
        plane_store_is_complete = .false.
        if( .not. self%l_on .or. .not. allocated(self%window) ) return
        plane_store_is_complete = all(self%here)
    end function plane_store_is_complete

    ! The complete store as the part file fname, written to a temporary and renamed
    subroutine plane_store_write_part( self, fname )
        class(flex_plane_store), intent(in) :: self
        class(string),           intent(in) :: fname
        type(string) :: tmp
        integer      :: u, status
        if( .not. self%is_complete() ) THROW_HARD('an incomplete plane store has no part file')
        tmp = fname//'.tmp'
        call fopen(u, file=tmp, access='STREAM', action='WRITE', status='REPLACE', iostat=status)
        if( status == 0 ) write(u, iostat=status) part_header(self, size(self%rows)), self%geometry%shconst, self%rows
        if( status == 0 ) write(u, iostat=status) self%window
        call fclose(u)
        ! the planes can always be prepared again: a file that could not be written is not there
        if( status == 0 )then
            call simple_rename(tmp, fname)
        else
            write(logfhandle,'(A)') '>>> FLEX_PCA HELD PLANES: no part file written; later passes prepare their planes'
            if( file_exists(tmp) ) call del_file(tmp)
        endif
        call tmp%kill
    end subroutine plane_store_write_part

    ! The windows of a part file into this store, whose selection holds the part's rows as one run; ok is .false.,
    ! and the store as it was, for a file that is missing, cut short or of other planes
    subroutine plane_store_read_part( self, fname, ok )
        class(flex_plane_store), intent(inout) :: self
        class(string),           intent(in)    :: fname
        logical,                 intent(out)   :: ok
        type(fplane_type) :: probe
        integer, allocatable :: rows(:)
        integer :: head(NHEAD), u, status, n, first
        real    :: shconst(3)
        ok = .false.
        if( .not. self%l_on ) return
        if( .not. file_exists(fname) ) return
        call fopen(u, file=fname, access='STREAM', action='READ', status='OLD', iostat=status)
        if( status == 0 ) read(u, iostat=status) head, shconst
        if( status == 0 )then
            n = head(2)
            if( head(1) /= PLANES_MAGIC .or. n < 1 .or. n > size(self%rows) ) status = 1
        endif
        if( status == 0 )then
            allocate(rows(n))
            read(u, iostat=status) rows
        endif
        first = 0
        if( status == 0 )then
            if( minval(rows) >= 1 .and. maxval(rows) <= size(self%slot) ) first = self%slot(rows(1))
            if( first < 1 .or. first+n-1 > size(self%rows) )then
                status = 1
            else if( any(self%rows(first:first+n-1) /= rows) )then
                status = 1
            endif
        endif
        if( status == 0 .and. .not. allocated(self%window) )then
            probe%frlims  = reshape(head(9:14),[3,2])
            probe%shconst = shconst
            probe%nyq     = head(15)
            allocate(probe%cmplx_plane(head(5):head(6),head(7):head(8)))
            call self%set_geometry(probe)
            if( .not. self%l_on ) status = 1
        endif
        if( status == 0 )then
            if( any(part_header(self, n) /= head) .or. any(self%geometry%shconst /= shconst) ) status = 1
        endif
        if( status == 0 ) read(u, iostat=status) self%window(:,:,first:first+n-1)
        call fclose(u)
        ok = status == 0
        if( ok ) self%here(first:first+n-1) = .true.
    end subroutine plane_store_read_part

    ! what a part file of n rows says of its planes
    function part_header( self, n ) result( head )
        class(flex_plane_store), intent(in) :: self
        integer,                 intent(in) :: n
        integer :: head(NHEAD)
        head        = 0
        head(1)     = PLANES_MAGIC
        head(2)     = n
        head(3:4)   = transfer(self%key, head(3:4))
        head(5:8)   = self%lims
        head(9:14)  = reshape(self%geometry%frlims, [6])
        head(15)    = self%geometry%nyq
        head(16:19) = self%wlims
        head(20)    = merge(1, 0, self%l_cached_key)
    end function part_header

    ! What a run's planes are prepared from beside the particles: the boxes, the sampling, the band, the whitening,
    ! and every row's shift and half
    integer(int64) function plane_preparation_key( params, build ) result( key )
        class(parameters), intent(in) :: params
        class(builder),    intent(in) :: build
        integer(int64), parameter :: MULTIPLIER = 48271_int64, MODULUS = 2147483647_int64
        integer :: i
        real    :: shift(2)
        key = 1_int64
        call fold(params%box)
        call fold(params%box_crop)
        call fold(transfer(params%smpd, 1))
        call fold(transfer(params%lp, 1))
        call fold(merge(1, 0, params%l_ml_reg))
        do i = 1, build%spproj_field%get_noris()
            shift = build%spproj_field%get_2Dshift(i)
            call fold(transfer(shift(1), 1))
            call fold(transfer(shift(2), 1))
            call fold(build%spproj_field%get_eo(i))
        end do
      contains
        subroutine fold( value )
            integer, intent(in) :: value
            key = modulo(key*MULTIPLIER + modulo(int(value,int64), MODULUS) + 1_int64, MODULUS)
        end subroutine fold
    end function plane_preparation_key

    ! a plane's samples inside the window wlims, h fastest
    subroutine pack_window( fpl, wlims, window )
        type(fplane_type), intent(in)  :: fpl
        integer,           intent(in)  :: wlims(4)
        real,              intent(out) :: window(:,:)
        integer :: h, k, t
        t = 0
        do k = wlims(3), wlims(4)
            do h = wlims(1), wlims(2)
                t = t + 1
                window(1,t) = real (fpl%cmplx_plane(h,k))
                window(2,t) = aimag(fpl%cmplx_plane(h,k))
                window(3,t) = real (fpl%transfer_plane(h,k))
                window(4,t) = aimag(fpl%transfer_plane(h,k))
                window(5,t) = fpl%ctfsq_plane(h,k)
            end do
        end do
    end subroutine pack_window

    ! the plane of geometry with bounds lims whose samples are window's inside wlims and zero elsewhere
    subroutine open_window( geometry, lims, wlims, window, fpl )
        type(fplane_type), intent(in)    :: geometry
        integer,           intent(in)    :: lims(4), wlims(4)
        real,              intent(in)    :: window(:,:)
        type(fplane_type), intent(inout) :: fpl
        integer :: h, k, t
        logical :: l_fits
        l_fits = allocated(fpl%cmplx_plane) .and. allocated(fpl%transfer_plane) .and. allocated(fpl%ctfsq_plane)
        if( l_fits ) l_fits = lbound(fpl%cmplx_plane,1) == lims(1) .and. ubound(fpl%cmplx_plane,1) == lims(2) .and. &
            &lbound(fpl%cmplx_plane,2) == lims(3) .and. ubound(fpl%cmplx_plane,2) == lims(4)
        if( .not. l_fits )then
            if( allocated(fpl%cmplx_plane)    ) deallocate(fpl%cmplx_plane)
            if( allocated(fpl%transfer_plane) ) deallocate(fpl%transfer_plane)
            if( allocated(fpl%ctfsq_plane)    ) deallocate(fpl%ctfsq_plane)
            allocate(fpl%cmplx_plane(lims(1):lims(2),lims(3):lims(4)), fpl%transfer_plane(lims(1):lims(2),lims(3):lims(4)), &
                &fpl%ctfsq_plane(lims(1):lims(2),lims(3):lims(4)))
        endif
        fpl%frlims         = geometry%frlims
        fpl%shconst        = geometry%shconst
        fpl%nyq            = geometry%nyq
        fpl%cmplx_plane    = cmplx(0.,0.)
        fpl%transfer_plane = cmplx(0.,0.)
        fpl%ctfsq_plane    = 0.
        t = 0
        do k = wlims(3), wlims(4)
            do h = wlims(1), wlims(2)
                t = t + 1
                fpl%cmplx_plane(h,k)    = cmplx(window(1,t), window(2,t))
                fpl%transfer_plane(h,k) = cmplx(window(3,t), window(4,t))
                fpl%ctfsq_plane(h,k)    = window(5,t)
            end do
        end do
    end subroutine open_window

    ! the samples of a held plane, 0 where the store holds none
    integer function plane_store_window_area( self ) result( area )
        class(flex_plane_store), intent(in) :: self
        area = 0
        if( allocated(self%window) ) area = size(self%window,2)
    end function plane_store_window_area

    ! the bytes of n particles' windows of area samples
    pure integer(int64) function plane_window_bytes( area, n )
        integer, intent(in) :: area, n
        plane_window_bytes = int(4*NVALUES,int64) * int(area,int64) * int(n,int64)
    end function plane_window_bytes

    integer function plane_bytes( fpl ) result( bytes )
        type(fplane_type), intent(in) :: fpl
        bytes = 0
        if( allocated(fpl%cmplx_plane) )    bytes = bytes + 8 * size(fpl%cmplx_plane)
        if( allocated(fpl%ctfsq_plane) )    bytes = bytes + 4 * size(fpl%ctfsq_plane)
        if( allocated(fpl%transfer_plane) ) bytes = bytes + 8 * size(fpl%transfer_plane)
    end function plane_bytes

    ! the held windows and the selection are given back, and the store is off
    subroutine drop_windows( self )
        class(flex_plane_store), intent(inout) :: self
        if( allocated(self%window) ) deallocate(self%window)
        if( allocated(self%slot)   ) deallocate(self%slot)
        if( allocated(self%rows)   ) deallocate(self%rows)
        if( allocated(self%here)   ) deallocate(self%here)
        self%geometry = fplane_type()
        self%lims     = 0
        self%wlims    = 0
        self%key      = 0_int64
        self%room     = 0_int64
        self%l_on     = .false.
        self%l_cached_key = .false.
    end subroutine drop_windows

    subroutine plane_store_kill( self )
        class(flex_plane_store), intent(inout) :: self
        call self%drop_windows
        if( allocated(self%cache) )then
            call self%cache%kill
            deallocate(self%cache)
        endif
        self%nserved     = 0
        self%nprepped    = 0
        self%nptcls_prep = 0
    end subroutine plane_store_kill

    subroutine write_bench( self, u )
        class(flex_plane_store), intent(in) :: self
        integer,                 intent(in) :: u
        integer(int64) :: bytes
        integer        :: nheld
        bytes = 0_int64
        nheld = 0
        if( allocated(self%window) )then
            bytes = plane_window_bytes(size(self%window,2), size(self%window,3))
            nheld = count(self%here)
        endif
        write(u,'(a,i0)')   'resident planes : ', nheld
        write(u,'(a,f0.6)') 'resident planes (GB) : ', real(bytes,dp)/1.d9
        write(u,'(a,i0)')   'resident hits (cumulative batches) : ', self%nserved
        write(u,'(a,i0)')   'prepared (cumulative batches) : ', self%nprepped
        write(u,'(a,i0)')   'prepared (cumulative particles) : ', self%nptcls_prep
    end subroutine write_bench

    ! Release the store once the embedding exists: the held planes are freed and the disk cache this
    ! run built is deleted (the caller owns the cache: the master or the shared-memory run)
    subroutine plane_store_release( self )
        class(flex_plane_store), intent(inout) :: self
        if( allocated(self%cache) ) call self%cache%delete
        call self%kill
    end subroutine plane_store_release

end module simple_flex_pca_planes
