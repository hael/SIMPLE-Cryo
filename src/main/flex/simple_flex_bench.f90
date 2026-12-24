!@descr: FLEX wall-time records for a run, a fit pass and the active intervals of one coupled system
module simple_flex_bench
use simple_defs,            only: dp, L_BENCH_GLOB
use simple_timer,           only: timer_int_kind, clock_count, tdiff
use simple_bench_io,        only: open_bench_report, load_average
use simple_syslib,          only: get_peak_rss_bytes, get_process_id
use simple_matcher_ptcl_io, only: ptcl_read_counts, ptcl_read_counts_now, ptcl_read_counts_since
use simple_parameters,      only: parameters
use simple_flex_pca_rounds, only: flex_pca_rounds
use simple_core_module_api, only: simple_exception
implicit none
private
#include "simple_local_flags.inc"

public :: flex_bench

integer, parameter :: MAX_PHASES = 32

! One clock on the calling thread. A lap ends the previous interval, so sibling phases never overlap.
type :: flex_bench
    private
    integer(timer_int_kind) :: first, last
    logical                 :: running = .false.
    integer                 :: n       = 0
    character(len=48)       :: names(MAX_PHASES)
    real(dp)                :: seconds(MAX_PHASES), total = 0.d0
    integer                 :: calls(MAX_PHASES)
    type(ptcl_read_counts)  :: reads
  contains
    procedure :: new
    procedure :: active
    procedure :: resume
    procedure :: lap
    procedure :: stop
    procedure :: report
    procedure :: kill
end type flex_bench

contains

    subroutine new( self )
        class(flex_bench), intent(inout) :: self
        call self%kill
        if( .not. L_BENCH_GLOB ) return
        self%reads = ptcl_read_counts_now()
        call self%resume
    end subroutine new

    subroutine kill( self )
        class(flex_bench), intent(inout) :: self
        self%running = .false.
        self%n = 0
        self%total = 0.d0
    end subroutine kill

    ! A fit's M-step only owns the clock during its own batches, reduction and solves.
    subroutine resume( self )
        class(flex_bench), intent(inout) :: self
        if( .not. L_BENCH_GLOB ) return
        self%first = clock_count()
        self%last = self%first
        self%running = .true.
    end subroutine resume

    pure logical function active( self )
        class(flex_bench), intent(in) :: self
        active = self%running
    end function active

    subroutine lap( self, name )
        class(flex_bench), intent(inout) :: self
        character(len=*),  intent(in)    :: name
        integer(timer_int_kind) :: now
        integer                 :: i
        if( .not. self%running ) return
        now = clock_count()
        do i = 1, self%n
            if( self%names(i) == name ) exit
        end do
        if( i > self%n )then
            if( i > MAX_PHASES .or. len_trim(name) > len(self%names(1)) ) THROW_HARD('invalid FLEX benchmark phase: '//name)
            self%n = i
            self%names(i) = name
            self%seconds(i) = 0.d0
            self%calls(i) = 0
        endif
        self%seconds(i) = self%seconds(i) + tdiff(now, self%last)
        self%calls(i) = self%calls(i) + 1
        ! Keep the bookkeeping itself out of the next phase. The outer clock includes it.
        self%last = clock_count()
    end subroutine lap

    subroutine stop( self, name )
        class(flex_bench), intent(inout) :: self
        character(len=*),  intent(in)    :: name
        if( .not. self%running ) return
        call self%lap(name)
        self%total = self%total + tdiff(clock_count(), self%first)
        self%running = .false.
    end subroutine stop

    ! The caller appends its workload and nested diagnostics, then closes the file.
    subroutine report( self, u, family, params, rounds, iter )
        class(flex_bench),      intent(in)  :: self
        integer,                intent(out) :: u
        character(len=*),       intent(in)  :: family
        class(parameters),      intent(in)  :: params
        class(flex_pca_rounds), intent(in)  :: rounds
        integer, optional,      intent(in)  :: iter
        type(ptcl_read_counts) :: io
        integer                :: i
        real(dp)               :: accounted, pct
        if( rounds%is_worker() )then
            call open_bench_report(u, family, iter, params%part, params%numlen)
            write(u,'(a)') '*** BENCHMARK CONTEXT ***'
            write(u,'(a)') 'role : worker'
            write(u,'(a,i0)') 'parts : ', params%nparts
        else
            call open_bench_report(u, family, iter)
            write(u,'(a)') '*** BENCHMARK CONTEXT ***'
            write(u,'(a,i0)') 'parts : ', rounds%nparts()
            write(u,'(a)') 'role : '//merge('master','shared', rounds%distributed())
        endif
        write(u,'(a,i0)') 'PID : ', get_process_id()
        if( rounds%is_worker() ) write(u,'(a,i0)') 'part : ', params%part
        if( present(iter) ) write(u,'(a,i0)') 'iteration : ', iter
        write(u,'(a,i0)') 'threads : ', params%nthr
        write(u,'(a,i0)') 'native box : ', params%box
        write(u,'(a,i0)') 'working box : ', params%box_crop
        write(u,'(a,f0.4)') 'working sampling (A) : ', params%smpd_crop
        write(u,'(a,f0.4)') 'low pass (A) : ', params%lp
        write(u,'(a,i0)') 'process peak RSS (bytes) : ', get_peak_rss_bytes()
        write(u,'(a,f0.2)') 'load average : ', load_average()
        if( family /= 'FLEX_MSTEP' )then
            io = ptcl_read_counts_since(self%reads)
            write(u,'(a,i0)') 'process stack requests : ', io%nrequests
            write(u,'(a,i0)') 'process stack requested (bytes) : ', io%bytes_req
            write(u,'(a,i0)') 'process stack read (bytes) : ', io%bytes_read
        endif
        write(u,'(a)') '*** TIMINGS (s) ***'
        do i = 1, self%n
            write(u,'(a,f0.6)') trim(self%names(i))//' : ', self%seconds(i)
        end do
        accounted = sum(self%seconds(:self%n))
        pct = 0.d0
        if( self%total > 0.d0 ) pct = 100.d0 * accounted / self%total
        write(u,'(a,f0.6)') 'total wall : ', self%total
        write(u,'(a,f0.6)') 'unaccounted : ', self%total - accounted
        write(u,'(a,f0.3)') 'accounted (%) : ', pct
        write(u,'(a)') '*** RELATIVE TIMINGS (%) ***'
        do i = 1, self%n
            pct = 0.d0
            if( self%total > 0.d0 ) pct = 100.d0 * self%seconds(i) / self%total
            write(u,'(a,f0.3)') trim(self%names(i))//' : ', pct
        end do
        write(u,'(a)') '*** BENCHMARK CONTEXT ***'
        do i = 1, self%n
            write(u,'(a,i0)') trim(self%names(i))//' calls : ', self%calls(i)
        end do
    end subroutine report

end module simple_flex_bench
