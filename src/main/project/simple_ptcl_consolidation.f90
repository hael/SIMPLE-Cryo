!@descr: the active particles of a project copied byte for byte into one MRC stack, every stack row pointing at it
module simple_ptcl_consolidation
use simple_defs,       only: dp, logfhandle
use simple_error,      only: simple_exception
use simple_fileio,     only: fname2format
use simple_imghead,    only: MrcImgHead
use simple_sp_project, only: sp_project
use simple_string,     only: string
use simple_syslib,     only: file_exists
use simple_timer,      only: tic, toc, timer_int_kind
implicit none
public :: consolidate_ptcl_stacks
private
#include "simple_local_flags.inc"

contains

    ! Drops the deselected particles and copies the images of the rest into stkout in project row order, then
    ! points every stack row at it (indstk = project row, nptcls_stk = particle count); rows keep their metadata.
    ! The particle layout changes, so a registered sigma2 state is dropped. The caller writes the project.
    subroutine consolidate_ptcl_stacks( spproj, stkout )
        class(sp_project), intent(inout) :: spproj
        class(string),     intent(in)    :: stkout
        integer(kind=8), parameter   :: BUFBYTES    = 268435456_8 ! copy buffer cap, 256 MB
        real(dp),        parameter   :: REPORT_SECS = 30._dp      ! seconds between progress lines
        real(dp),        parameter   :: RATE_WEIGHT = 0.2_dp      ! weight of the latest interval in the rate
        integer(kind=1), allocatable :: buf(:)
        type(MrcImgHead)        :: hed_out, hed_src
        type(string)            :: stkname
        integer(kind=8)         :: imgbytes, ncopied, ncopied_rep, nbytes_tot
        integer(timer_int_kind) :: t_copy
        real(dp)                :: t_report, rate_avg
        integer                 :: ldim_ref(3), mode_ref, nptcls, nstks, istk, iptcl, fromp, top
        integer                 :: run_row, run_ind, run_len, max_run, stkind, indstk, src_unit, out_unit, ios
        logical                 :: l_ref
        real                    :: smpd
        if( spproj%get_nstks() == 0 ) THROW_HARD('no particle stacks; consolidate_ptcl_stacks')
        call spproj%prune_particles
        nptcls = spproj%os_ptcl2D%get_noris()
        nstks  = spproj%get_nstks()
        if( nptcls < 1 .or. nstks < 1 ) THROW_HARD('no active particles; consolidate_ptcl_stacks')
        do istk = 1, nstks
            stkname = spproj%os_stk%get_str(istk, 'stk')
            if( stkname .eq. stkout ) THROW_HARD('a source stack is the output; run in a new execution directory')
        end do
        ! the output header is the first stack's, sized to every particle and without extended header
        l_ref   = .false.
        stkname = spproj%os_stk%get_str(1, 'stk')
        call open_src
        close(src_unit)
        hed_out  = hed_src
        ldim_ref = hed_out%getDims()
        mode_ref = hed_out%getMode()
        smpd     = spproj%get_smpd()
        imgbytes = int(ldim_ref(1),kind=8) * int(ldim_ref(2),kind=8) * int(hed_out%bytesPerPix(),kind=8)
        l_ref    = .true.
        if( hed_out%pixIsComplex() ) THROW_HARD('Fourier particle stacks cannot be consolidated')
        if( imgbytes < 1_8 ) THROW_HARD('empty images in the first stack: '//stkname%to_char())
        call hed_out%setDims([ldim_ref(1), ldim_ref(2), nptcls])
        call hed_out%setPixSz(smpd)
        hed_out%nsymbt = 0
        open(newunit=out_unit, file=stkout%to_char(), status='replace', action='write', access='stream', iostat=ios)
        if( ios /= 0 ) THROW_HARD('cannot create the consolidated stack '//stkout%to_char())
        call hed_out%write(out_unit)
        ! a run is consecutive project rows at consecutive images of one stack: one read and one write
        max_run = int(min(int(nptcls,kind=8), max(1_8, BUFBYTES / imgbytes)))
        allocate(buf(imgbytes * int(max_run,kind=8)))
        nbytes_tot = int(nptcls,kind=8) * imgbytes
        write(logfhandle,'(A,I0,A,I0,A,F8.2,A)') '>>> COPYING ', nptcls, ' PARTICLES FROM ', nstks, ' STACKS, ', &
            &real(nbytes_tot)/1.e9, ' GB'
        call flush(logfhandle)
        ncopied     = 0_8
        ncopied_rep = 0_8
        run_row     = 0
        run_ind     = 0
        t_report    = 0._dp
        rate_avg    = 0._dp
        t_copy      = tic()
        do istk = 1, nstks
            stkname = spproj%os_stk%get_str(istk, 'stk')
            call open_src
            fromp   = spproj%os_stk%get_fromp(istk)
            top     = spproj%os_stk%get_top(istk)
            run_len = 0
            do iptcl = fromp, top
                call spproj%map_ptcl_ind2stk_ind('ptcl2D', iptcl, stkind, indstk)
                if( stkind /= istk ) THROW_HARD('particle row outside its stack range; consolidate_ptcl_stacks')
                if( indstk > hed_src%getStackSz() ) THROW_HARD('particle index beyond its stack: '//stkname%to_char())
                if( run_len > 0 )then
                    if( indstk == run_ind + run_len .and. run_len < max_run )then
                        run_len = run_len + 1
                        cycle
                    endif
                    call copy_run
                endif
                run_row = iptcl
                run_ind = indstk
                run_len = 1
            end do
            if( run_len > 0 ) call copy_run
            close(src_unit)
        end do
        close(out_unit)
        deallocate(buf)
        if( ncopied /= int(nptcls,kind=8) * imgbytes ) THROW_HARD('consolidated stack is incomplete')
        ! every stack row points at the consolidated stack and keeps its other fields
        do istk = 1, nstks
            call spproj%os_stk%set(istk, 'stk',        stkout)
            call spproj%os_stk%set(istk, 'nptcls_stk', nptcls)
        end do
        do iptcl = 1, nptcls
            call spproj%os_ptcl2D%set(iptcl, 'indstk', iptcl)
            call spproj%os_ptcl3D%set(iptcl, 'indstk', iptcl)
        end do
        call spproj%projinfo%delete_entry('sigma2_state')
        write(logfhandle,'(A,F10.2,A)') '>>> ', real(ncopied)/1.e9, ' GB COPIED INTO '//stkout%to_char()
        call hed_out%kill
        call hed_src%kill

    contains

        ! every stack must match the first in box and pixel mode
        subroutine open_src
            integer :: dims(3)
            if( fname2format(stkname) /= 'M' ) THROW_HARD('only MRC stacks can be consolidated: '//stkname%to_char())
            if( .not. file_exists(stkname) ) THROW_HARD('particle stack not found: '//stkname%to_char())
            open(newunit=src_unit, file=stkname%to_char(), status='old', action='read', access='stream', iostat=ios)
            if( ios /= 0 ) THROW_HARD('cannot open particle stack: '//stkname%to_char())
            call hed_src%new
            call hed_src%read(src_unit)
            if( .not. l_ref ) return
            dims = hed_src%getDims()
            if( dims(1) /= ldim_ref(1) .or. dims(2) /= ldim_ref(2) ) &
                &THROW_HARD('stack box differs from the first stack: '//stkname%to_char())
            if( hed_src%getMode() /= mode_ref ) &
                &THROW_HARD('stack pixel mode differs from the first stack: '//stkname%to_char())
        end subroutine open_src

        subroutine copy_run
            integer(kind=8) :: nbytes, src_pos, dst_pos
            nbytes  = int(run_len,kind=8) * imgbytes
            src_pos = int(hed_src%firstDataByte(),kind=8) + int(run_ind - 1,kind=8) * imgbytes
            dst_pos = int(hed_out%firstDataByte(),kind=8) + int(run_row - 1,kind=8) * imgbytes
            read(src_unit, pos=src_pos, iostat=ios) buf(1:nbytes)
            if( ios /= 0 ) THROW_HARD('cannot read particle images: '//stkname%to_char())
            write(out_unit, pos=dst_pos, iostat=ios) buf(1:nbytes)
            if( ios /= 0 ) THROW_HARD('cannot write the consolidated stack '//stkout%to_char())
            ncopied = ncopied + nbytes
            run_len = 0
            call report_progress
        end subroutine copy_run

        ! volume, share, recent rate and time left at that rate, every REPORT_SECS seconds; the rate is
        ! a running average of the intervals, so a slowdown shows in the time left
        subroutine report_progress
            real(dp) :: t_now, rate
            t_now = toc(t_copy)
            if( t_now - t_report < REPORT_SECS ) return
            rate = real(ncopied - ncopied_rep,kind=dp) / 1.e6_dp / (t_now - t_report)
            if( rate_avg > 0._dp )then
                rate_avg = (1._dp - RATE_WEIGHT) * rate_avg + RATE_WEIGHT * rate
            else
                rate_avg = rate
            endif
            t_report    = t_now
            ncopied_rep = ncopied
            write(logfhandle,'(A,F8.2,A,F8.2,A,F5.1,A,F8.1,A,F7.1,A)') '>>> COPIED ', real(ncopied)/1.e9, ' OF ',&
                &real(nbytes_tot)/1.e9, ' GB (', 100.*real(ncopied)/real(nbytes_tot), ' %), ', rate_avg, ' MB/S, ',&
                &real(nbytes_tot - ncopied) / (rate_avg * 1.e6 * 60.), ' MIN LEFT'
            call flush(logfhandle)
        end subroutine report_progress

    end subroutine consolidate_ptcl_stacks

end module simple_ptcl_consolidation
