!@descr: benchmark report files: one per family (and partition) in BENCH/, one record appended per report
module simple_bench_io
use simple_defs,         only: dp
use simple_string,       only: string
use simple_string_utils, only: int2str_pad
use simple_fileio,       only: fopen
use simple_syslib,       only: dir_exists, file_exists, simple_mkdir, get_peak_rss_bytes, get_node_mem_in_use_bytes
implicit none

public :: BENCH_DIR, bench_report_fname, open_bench_report, write_rec3D_assembly_common, load_average
public :: write_process_bench_context, write_bench_total, write_bench_team, write_bench_lifetimes
private

character(len=*), parameter :: BENCH_DIR = 'BENCH'

contains

    ! BENCH/<FAMILY>_BENCH.txt, or BENCH/<FAMILY>_BENCH_PARTppp.txt for the reports of one partition
    function bench_report_fname( family, part, numlen ) result( fname )
        character(len=*),  intent(in) :: family
        integer, optional, intent(in) :: part, numlen
        type(string) :: fname
        integer      :: nlen
        if( present(part) )then
            nlen = 1
            if( present(numlen) ) nlen = max(1, numlen)
            fname = string(BENCH_DIR//'/'//trim(family)//'_BENCH_PART'//int2str_pad(part, nlen)//'.txt')
        else
            fname = string(BENCH_DIR//'/'//trim(family)//'_BENCH.txt')
        endif
    end function bench_report_fname

    ! Opens the family's report file for appending one record, creating BENCH/ when it is missing, and writes
    ! the record header: the family, and the iteration and partition when given. Each partition has a file of
    ! its own, so concurrent workers never append to the same file.
    subroutine open_bench_report( fnr, family, iter, part, numlen )
        integer,           intent(out) :: fnr
        character(len=*),  intent(in)  :: family
        integer, optional, intent(in)  :: iter, part, numlen
        type(string) :: fname
        logical      :: l_exists
        if( .not. dir_exists(BENCH_DIR) ) call simple_mkdir(BENCH_DIR, verbose=.false.)
        fname = bench_report_fname(family, part, numlen)
        l_exists = file_exists(fname)
        call fopen(fnr, FILE=fname, STATUS='UNKNOWN', ACTION='WRITE', POSITION='APPEND')
        if( l_exists ) write(fnr,'(a)') ''
        write(fnr,'(a)') '*** BENCHMARK RECORD ***'
        write(fnr,'(a,a)') 'record family    : ', trim(family)
        if( present(iter) ) write(fnr,'(a,i0)') 'record iteration : ', iter
        if( present(part) ) write(fnr,'(a,i0)') 'record partition : ', part
        call fname%kill
    end subroutine open_bench_report

    ! The section the 3D assembly record (REC_ASSEMBLE) ends with: the phases under fixed
    ! labels, each the sum of the record's own timings that the caller passes; other is the rest of the total
    subroutine write_rec3D_assembly_common( fnr, rt_reduce, rt_chain, rt_solve, rt_nu, rt_proj, rt_tot )
        integer,  intent(in) :: fnr
        real(dp), intent(in) :: rt_reduce, rt_chain, rt_solve, rt_nu, rt_proj, rt_tot
        write(fnr,'(a)') ''
        write(fnr,'(a)') '*** BACKEND-COMMON TIMINGS (s) ***'
        write(fnr,'(a,1x,f0.3)') 'rec3D assembly read and sum of parts  :', rt_reduce
        write(fnr,'(a,1x,f0.3)') 'rec3D assembly trailing chain         :', rt_chain
        write(fnr,'(a,1x,f0.3)') 'rec3D assembly solve, fsc and maps    :', rt_solve
        write(fnr,'(a,1x,f0.3)') 'rec3D assembly nonuniform filter      :', rt_nu
        write(fnr,'(a,1x,f0.3)') 'rec3D assembly project write          :', rt_proj
        write(fnr,'(a,1x,f0.3)') 'rec3D assembly other                  :', &
            &max(0._dp, rt_tot - rt_reduce - rt_chain - rt_solve - rt_nu - rt_proj)
        write(fnr,'(a,1x,f0.3)') 'rec3D assembly total time             :', rt_tot
    end subroutine write_rec3D_assembly_common

    ! The process and the machine a record was made on: what its seconds and memory have to be read against
    subroutine write_process_bench_context( fnr, prefix, pid, nthr )
        integer,          intent(in) :: fnr, pid, nthr
        character(len=*), intent(in) :: prefix
        write(fnr,'(a,i0)')   prefix//' process pid                 : ', pid
        write(fnr,'(a,i0)')   prefix//' threads                     : ', nthr
        write(fnr,'(a,f0.2)') prefix//' load average                : ', load_average()
        write(fnr,'(a,i0)')   prefix//' peak RSS (bytes)            : ', get_peak_rss_bytes()
        write(fnr,'(a,i0)')   prefix//' node memory in use (bytes)  : ', get_node_mem_in_use_bytes()
    end subroutine write_process_bench_context

    ! The lines a timings section ends with: the total and the share of it that the steps above add up to
    subroutine write_bench_total( fnr, prefix, rt_steps, rt_tot )
        integer,          intent(in) :: fnr
        character(len=*), intent(in) :: prefix
        real(dp),         intent(in) :: rt_steps, rt_tot
        write(fnr,'(a,1x,f0.3)') prefix//' total time                  :', rt_tot
        if( rt_tot > 0._dp ) write(fnr,'(a,1x,f0.2)') prefix//' % accounted for             :', 100._dp * rt_steps / rt_tot
    end subroutine write_bench_total

    ! A parallel region whose threads each do whole pieces: the thread-seconds ts of the pieces, the region's wall
    ! time, the team, and their ratio
    subroutine write_bench_team( fnr, prefix, ts, wall, nthr )
        integer,          intent(in) :: fnr, nthr
        character(len=*), intent(in) :: prefix
        real(dp),         intent(in) :: ts, wall
        character(len=*), parameter :: LABELS(4) = [character(len=17) :: '', ' region wall time', ' threads', ' load balance']
        write(fnr,'(a,a,1x,f0.3)') prefix//LABELS(1), ':', ts
        write(fnr,'(a,a,1x,f0.3)') prefix//LABELS(2), ':', wall
        write(fnr,'(a,a,1x,i0)')   prefix//LABELS(3), ':', nthr
        if( wall > 0._dp ) write(fnr,'(a,a,1x,f0.3)') prefix//LABELS(4), ':', ts / (wall * real(nthr,dp))
    end subroutine write_bench_team

    ! A picker's lines of its state's lifetimes: the times it built the state of a micrograph's geometry against the
    ! micrographs it picked, and the bytes held by what lasts the process, a geometry and a micrograph
    subroutine write_bench_lifetimes( fnr, prefix, nbuilds, nmics, bytes )
        use, intrinsic :: iso_fortran_env, only: int64
        integer,          intent(in) :: fnr, nbuilds, nmics
        character(len=*), intent(in) :: prefix
        integer(int64),   intent(in) :: bytes(3) ! the process's, the geometry's, the micrograph's
        write(fnr,'(a,i0,a,i0)') prefix//' geometry builds             : ', nbuilds, ' of ', nmics
        write(fnr,'(a,3(a,i0))') prefix//' bytes held                  :', ' process ', bytes(1), ' geometry ', bytes(2),&
            &' micrograph ', bytes(3)
    end subroutine write_bench_lifetimes

    ! the one-minute load average (-1 when unavailable), written beside a benchmark's timings
    real function load_average()
        use, intrinsic :: iso_c_binding, only: c_int, c_double
        interface
            integer(c_int) function getloadavg( loadavg, nelem ) bind(C, name='getloadavg')
                import :: c_int, c_double
                integer(c_int), value :: nelem
                real(c_double) :: loadavg(*)
            end function getloadavg
        end interface
        real(c_double) :: loads(3)
        load_average = -1.
        if( getloadavg(loads, 3_c_int) >= 1 ) load_average = real(loads(1))
    end function load_average

end module simple_bench_io
