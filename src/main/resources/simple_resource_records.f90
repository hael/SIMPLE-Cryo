!@descr: the RESOURCES bench records: each role's estimate, its terms and charged estimate beside the measured peak and its kind
! A measured value names its kind (a footprint or resident-set high-water mark, over the process's life or over an
! interval, or MLX's allocator figures); a value that was not measured is -1 with the kind missing. A footprint
! counts the GPU's buffers on unified memory, so it is compared with the host and device terms together.
module simple_resource_records
use, intrinsic :: iso_fortran_env, only: int64, real64
use simple_resource_demand,        only: demand, byte_sum, byte_charge
use simple_syslib,                 only: memory_sample, get_process_id
implicit none

public :: write_resources_record, write_resources_survey, write_resources_plan, write_resources_cores, measured_kind
private

character(len=*), parameter :: FAMILY       = 'RESOURCES'
character(len=*), parameter :: FAMILY_STATE = 'RESOURCES_STATE' ! a state's assembly on a lane, a file a state

contains

    ! the kind of a sample's high-water marks: over the process's life (l_lifetime) or over the interval just
    ! ended, of its footprint or resident set; missing when the sample read none
    function measured_kind( sample, l_lifetime ) result( kind )
        type(memory_sample), intent(in) :: sample
        logical,             intent(in) :: l_lifetime
        character(len=:), allocatable :: kind
        select case(sample%kind)
            case(1)
                kind = merge('lifetime_footprint_hwm', 'interval_footprint_hwm', l_lifetime)
            case(2)
                kind = merge('lifetime_rss_hwm     ', 'interval_rss_hwm     ', l_lifetime)
                kind = trim(kind)
            case DEFAULT
                kind = 'missing'
        end select
    end function measured_kind

    ! one record of a role's demand at a batch of nptcls and nthr threads in a stage, beside its measured peak
    ! (bytes, -1 when missing) of that kind, charged at safety times the estimate; dev_peak and dev_cache: MLX's
    ! allocator peak and cache (-1 when none); part and numlen for a part's own file; state for the file of a state
    ! that a lane assembles
    subroutine write_resources_record( d, iter, nptcls, nthr, stage, measured, kind, safety, dev_peak, dev_cache, &
        &part, numlen, allocation, state, interval, seconds, idle )
        use simple_bench_io, only: open_bench_report
        class(demand),              intent(in) :: d
        integer,                    intent(in) :: iter, nptcls, nthr
        character(len=*),           intent(in) :: stage, kind
        integer(int64),             intent(in) :: measured, dev_peak, dev_cache
        real,                       intent(in) :: safety
        integer,          optional, intent(in) :: part, numlen
        character(len=*), optional, intent(in) :: allocation ! the allocation record the part read, as its text
        integer,          optional, intent(in) :: state
        character(len=*), optional, intent(in) :: interval
        real(real64),     optional, intent(in) :: seconds
        integer(int64),   optional, intent(in) :: idle
        character(len=:), allocatable :: name
        integer(int64) :: host, dev, est, nbytes
        logical        :: l_device
        integer        :: fnr, i
        host = d%host_bytes(nptcls, nthr)
        dev  = d%device_bytes(nptcls)
        est  = host
        if( index(kind, 'footprint') > 0 ) est = byte_sum(host, dev)
        if( present(state) )then
            call open_bench_report(fnr, FAMILY_STATE, iter=iter, part=state)
        else
            call open_bench_report(fnr, FAMILY, iter=iter, part=part, numlen=numlen)
        endif
        write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
        write(fnr,'(a,a)')  key('role'),               d%role_name()
        if( present(interval) )then
            write(fnr,'(a,i0)') key('PID'), get_process_id()
            write(fnr,'(a,a)') key('interval'), trim(interval)
        endif
        if( present(idle) ) write(fnr,'(a,i0)') key('idle pool (bytes)'), idle
        if( present(seconds) ) write(fnr,'(a,f0.6)') key('interval wall (s)'), seconds
        write(fnr,'(a,a)')  key('stage'),              trim(stage)
        write(fnr,'(a,i0)') key('batch (particles)'),  nptcls
        write(fnr,'(a,i0)') key('threads'),            nthr
        do i = 1, d%nterms_held()
            call d%term(i, nptcls, nthr, name, nbytes, l_device)
            write(fnr,'(a,i0)') key(merge('device ', 'host   ', l_device)//'term '//name), nbytes
        end do
        write(fnr,'(a,i0)')   key('estimate host (bytes)'),    host
        write(fnr,'(a,i0)')   key('estimate device (bytes)'),  dev
        write(fnr,'(a,i0)')   key('estimate (bytes)'),         est
        write(fnr,'(a,f0.3)') key('safety factor'),            safety
        write(fnr,'(a,i0)')   key('charged estimate (bytes)'), byte_charge(safety, est)
        write(fnr,'(a,i0)')   key('measured (bytes)'),         measured
        write(fnr,'(a,a)')    key('measured kind'),            trim(kind)
        if( measured >= 0_int64 .and. est > 0_int64 )then
            write(fnr,'(a,f0.4)') key('measured over estimate'), real(measured, real64) / real(est, real64)
        else
            write(fnr,'(a,a)') key('measured over estimate'), 'missing'
        endif
        write(fnr,'(a,a)')    key('largest term'),             d%largest_term(nptcls, nthr)
        write(fnr,'(a,i0)')   key('MLX allocator peak (bytes)'), dev_peak
        write(fnr,'(a,i0)')   key('MLX cache (bytes)'),        dev_cache
        if( present(allocation) ) call write_allocation(fnr, allocation)
        close(fnr)
    end subroutine write_resources_record

    ! an iteration's plan: its one-line description and the master's threads
    subroutine write_resources_plan( iter, line, nthr_master )
        use simple_bench_io, only: open_bench_report
        integer,          intent(in) :: iter, nthr_master
        character(len=*), intent(in) :: line
        integer :: fnr
        call open_bench_report(fnr, FAMILY, iter=iter)
        write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
        write(fnr,'(a,a)')  key('role'), 'plan'
        write(fnr,'(a,a)')  key('plan'), trim(line)
        write(fnr,'(a,i0)') key('master threads'), nthr_master
        close(fnr)
    end subroutine write_resources_plan

    ! the cores a process or its threads may run on at one point of iteration iter (empty where the system does
    ! not say), under what names them
    subroutine write_resources_cores( iter, what, cores, part, numlen )
        use simple_bench_io, only: open_bench_report
        integer,           intent(in) :: iter
        character(len=*),  intent(in) :: what, cores
        integer, optional, intent(in) :: part, numlen
        integer :: fnr
        call open_bench_report(fnr, FAMILY, iter=iter, part=part, numlen=numlen)
        write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
        write(fnr,'(a,a)') key('role'), 'cores'
        if( len_trim(cores) > 0 )then
            write(fnr,'(a,a)') key(what), trim(cores)
        else
            write(fnr,'(a,a)') key(what), 'unknown'
        endif
        close(fnr)
    end subroutine write_resources_cores

    ! the run's survey and allowance, once, under the caps ncpus and ngpus; look_gpu where the run's plan looked at the
    ! GPU, so that the record shows the device and the device memory the plan divided
    subroutine write_resources_survey( ncpus, ngpus, look_gpu )
        use simple_bench_io, only: open_bench_report
        use simple_node,     only: node, allowance
        integer, intent(in) :: ncpus, ngpus
        logical, intent(in) :: look_gpu
        type(node)      :: survey
        type(allowance) :: allowed
        integer         :: fnr
        call survey%new(look_gpu=look_gpu)
        call allowed%new(survey, ncpus, ngpus)
        call open_bench_report(fnr, FAMILY)
        write(fnr,'(a)') '*** BENCHMARK CONTEXT ***'
        write(fnr,'(a,a)') key('role'), 'node'
        call survey%print(fnr, '(a,t42,": ",a)')
        call allowed%print(fnr, '(a,t42,": ",a)')
        close(fnr)
        call allowed%kill
        call survey%kill
    end subroutine write_resources_survey

    ! the allocation record's lines, each under the record's key column
    subroutine write_allocation( fnr, txt )
        integer,          intent(in) :: fnr
        character(len=*), intent(in) :: txt
        integer :: i0, i1, icolon
        i0 = 1
        do while( i0 <= len(txt) )
            i1 = index(txt(i0:), new_line('a'))
            if( i1 == 0 )then
                i1 = len(txt) + 1
            else
                i1 = i0 + i1 - 1
            endif
            icolon = index(txt(i0:i1-1), ':')
            if( icolon > 1 ) write(fnr,'(a,a)') key('allocation '//txt(i0:i0+icolon-2)), trim(adjustl(txt(i0+icolon:i1-1)))
            i0 = i1 + 1
        end do
    end subroutine write_allocation

    ! the record's key column
    function key( name ) result( k )
        character(len=*), intent(in) :: name
        character(len=:), allocatable :: k
        k = 'resources '//trim(name)
        if( len(k) < 40 ) k = k//repeat(' ', 40 - len(k))
        k = k//': '
    end function key

end module simple_resource_records
