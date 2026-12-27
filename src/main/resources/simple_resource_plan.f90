!@descr: the resource plan of a run: lanes, threads, cores, shares and part count from an allowance and demands
! The rule: every lane runs the route the mlx key names, the GPU or the CPU; as many lanes as memory holds; every
! lane the same team, the threads the command line gives or the cores divided evenly over the lanes, with what the
! division leaves over unused. The parts are of equal size and an iteration waits for the last one, so the run goes
! at the pace of its slowest part: lanes of two kinds or of unequal teams are never planned. The master reserves no
! cores: it and the lanes compute in turn, so each has the whole allowance. A lane is admitted only while its
! charged estimate (the safety factor times the estimate, plus the MLX cache limit on a GPU lane) fits the headroom.
module simple_resource_plan
use, intrinsic :: iso_fortran_env, only: int64, real64
use simple_cmdline,                only: cmdline
use simple_error,                  only: simple_exception
use simple_node,                   only: allowance
use simple_resource_demand,        only: demand, byte_sum, byte_product, byte_charge
use simple_allocation_record,      only: allocation_record
implicit none

public :: resource_plan, check_plan_keys, most_lanes, exchange_in_memory, choose_exchange_carrier
public :: part_charge_bytes
public :: PLAN_FITS, PLAN_NO_CORES, PLAN_NO_MEMORY, PLAN_NO_GPU
private
#include "simple_local_flags.inc"

integer, parameter :: PLAN_FITS = 0, PLAN_NO_CORES = 1, PLAN_NO_MEMORY = 2, PLAN_NO_GPU = 3

type :: resource_plan
    private
    character(len=:), allocatable :: why                      ! what did not fit, empty when the plan fits
    integer(int64)                :: room           = 0       ! host bytes the last admission left beside every charge
    integer(int64)                :: device_share   = 0       ! device bytes of each lane on the GPU, its MLX cache limit included
    integer(int64)                :: cache_limit    = 0       ! the MLX cache limit of each lane on the GPU
    integer(int64)                :: charged        = 0       ! a lane's charged host estimate (and device on shared memory), its particle store included
    integer(int64)                :: store          = 0       ! of a lane's charge, the particle store it is granted
    integer(int64)                :: store_need     = 0       ! the store that holds every particle of a part; 0: the demand names none
    integer(int64)                :: charged_master = 0       ! the master's host estimate and, on shared memory, what its device steps take beyond the lanes'
    integer(int64)                :: master_cache   = -1      ! the MLX cache limit of the master's device steps on shared memory; -1 none
    integer(int64)                :: charged_device = 0       ! a lane's charged device demand on the GPU, its cache limit included
    integer(int64)                :: device_total   = 0       ! the allowance's device bytes
    integer(int64)                :: headroom       = 0       ! the host bytes the plan was made against
    integer(int64)                :: exchange       = 0       ! the shared backing of the parts' exchange the plan holds
    integer                       :: nlanes         = 0
    logical                       :: l_gpu          = .false. ! every lane is on the GPU, none otherwise
    integer                       :: nadmitted      = 0
    integer                       :: nparts         = 0
    integer                       :: team           = 0       ! threads of a lane
    integer                       :: ncores         = 0       ! the allowance's cores: the master's threads
    integer                       :: batch          = 0
    integer                       :: master_batch   = 0
    integer                       :: at_once        = 0       ! the lanes that assemble a state each at once; 0: the master assembles
    integer                       :: status         = PLAN_NO_CORES
    logical                       :: l_shared       = .false. ! the GPU's memory is the host's
    integer(int64)                :: serial_peak    = 0       ! charged device bytes for a master step between rounds
    logical                       :: l_unified      = .false. ! the allowance's GPU memory is the host's (a master's device steps too)
    logical                       :: l_team_given   = .false. ! the team is the command line's
    logical                       :: exists         = .false.
  contains
    procedure :: new
    procedure :: refuse
    procedure :: admit
    procedure :: fits
    procedure :: why_not
    procedure :: lanes
    procedure :: gpu_lanes
    procedure :: admitted
    procedure :: parts
    procedure :: lane_threads
    procedure :: master_threads
    procedure :: headroom_bytes
    procedure :: lane_host_bytes
    procedure :: lane_store_bytes
    procedure :: store_whole
    procedure :: lane_device_bytes
    procedure :: master_cache_bytes
    procedure :: exchange_room
    procedure :: hold_exchange
    procedure :: batch_size
    procedure :: on_gpu
    procedure :: shares_host
    procedure :: assembling
    procedure :: allocation
    procedure :: fill_lanes
    procedure :: describe
    procedure :: kill
    procedure, private :: charges
    procedure, private :: grant_spare
    procedure, private :: charge_master
end type resource_plan

interface
    module subroutine run_all_resource_plan_tests()
    end subroutine run_all_resource_plan_tests
end interface
public :: run_all_resource_plan_tests

contains

    ! the most lanes the allowance's cores give: teams of team threads where the command line gives them (team
    ! above 0), of at least RES_LANE_MIN_NTHR otherwise; one lane on a smaller node
    integer function most_lanes( allowed, team )
        use simple_defs_resources, only: RES_LANE_MIN_NTHR
        class(allowance),  intent(in) :: allowed
        integer, optional, intent(in) :: team
        integer :: least
        least = RES_LANE_MIN_NTHR
        if( present(team) )then
            if( team > 0 ) least = team
        endif
        most_lanes = max(1, allowed%cores() / least)
        if( allowed%cores() < 1 ) most_lanes = 0
    end function most_lanes

    ! the plan of nlanes lanes from the allowance, every lane on the GPU (l_gpu_route, which needs a GPU in the
    ! allowance) or every lane on the CPU. A lane's team is team where the command line gives it (above 0), the
    ! cores divided evenly over the lanes otherwise. The demands are a part's on a CPU lane and on a GPU lane at the
    ! lanes' team, and the master's; s_part and s_master are the safety factors of the roles; a part's batch is at
    ! most nptcls_part, and on the GPU batch_most where given, unless the owner supplies a fixed batch_capacity. The
    ! plan does not fit when the lanes' teams outnumber the cores, when the device does not hold a share for each lane
    ! or when their charged estimates exceed the headroom: the caller then asks for fewer lanes, from most_lanes down.
    ! One lane takes a given team larger than the cores as it is. assembly, at_once: the lanes assemble the run's
    ! states after their parts, at_once of them at a time, each at the demand assembly: a lane is then charged the
    ! larger of its part and its assembly
    subroutine new( self, allowed, nlanes, part_cpu, part_gpu, master, s_part, s_master, nptcls_part, l_gpu_route, team, &
        &assembly, at_once, batch_capacity, serial_device, batch_most, cache_least, released )
        use simple_defs_resources, only: RES_PARTS_PER_LANE
        use simple_defs,           only: BATCHTHRSZ
        use simple_gpu_budget,     only: gpu_runtime_reserve
        use simple_string_utils,   only: int2str
        class(resource_plan),    intent(inout) :: self
        class(allowance),        intent(in)    :: allowed
        integer,                 intent(in)    :: nlanes
        class(demand),           intent(in)    :: part_cpu, part_gpu, master
        real,                    intent(in)    :: s_part, s_master
        integer,                 intent(in)    :: nptcls_part
        logical,                 intent(in)    :: l_gpu_route
        integer,       optional, intent(in)    :: team
        class(demand), optional, intent(in)    :: assembly
        integer,       optional, intent(in)    :: at_once, batch_capacity
        logical,       optional, intent(in)    :: serial_device
        integer,       optional, intent(in)    :: batch_most
        real,          optional, intent(in)    :: cache_least ! the lanes may be planned with this much of their caches
        logical,       optional, intent(in)    :: released    ! a lane gives its part's memory back, all but its store
        integer(int64) :: avail, reserve, cache_spare, cache, kept
        integer        :: itry
        real           :: frac
        logical        :: l_gpu, l_fits, l_host_kept
        call self%kill
        self%exists   = .true.
        self%ncores   = allowed%cores()
        self%headroom = allowed%host_bytes()
        self%team     = allowed%team(nlanes)
        if( present(team) )then
            if( team > 0 )then
                self%team         = team
                self%l_team_given = .true.
            endif
        endif
        if( nlanes < 1 .or. self%ncores < 1 .or. (nlanes > 1 .and. int(nlanes,int64) * self%team > self%ncores) )then
            self%status = PLAN_NO_CORES
            self%why    = 'no lane fits the cores'
            return
        endif
        if( l_gpu_route .and. allowed%gpus() < 1 )then
            self%status = PLAN_NO_GPU
            self%why    = 'the GPU route without a usable GPU'
            return
        endif
        l_gpu          = l_gpu_route
        self%l_gpu     = l_gpu
        self%l_unified = allowed%shares_host()
        self%l_shared  = l_gpu .and. self%l_unified
        reserve        = gpu_runtime_reserve(allowed%shares_host())
        ! the batch: the route's preferred batch, at most the part's particles
        self%batch = int(max(1_int64,min(int(nptcls_part,int64),int(self%team,int64)*BATCHTHRSZ)))
        ! a part on the card may cut its batch to its work share
        if( present(batch_most) .and. l_gpu )then
            self%batch = max(1, min(self%batch, batch_most))
        endif
        ! Some algorithms allocate their entire batch even on the shortest shard.
        if( present(batch_capacity) )then
            if( batch_capacity < 1 )then
                call self%refuse(PLAN_NO_MEMORY,'invalid batch capacity')
                return
            endif
            self%batch = batch_capacity
            self%master_batch = batch_capacity
        endif
        if( l_gpu )then
            self%device_total = allowed%device_bytes()
            ! Report a fixed master peak including its cache. Only charge_master accounts for the overlap.
            if( present(serial_device) )then
                if( serial_device ) self%serial_peak = byte_charge(s_master,master%device_bytes(self%master_batch))
            endif
        endif
        if( present(at_once) ) self%at_once = max(1, min(at_once, nlanes))
        ! between its parts a lane keeps its host bytes, or with released its particle store alone; one that assembles
        ! keeps them
        l_host_kept = .true.
        if( present(released) ) l_host_kept = .not. released
        if( present(assembly) ) l_host_kept = .true.
        ! the lanes' caches whole; where they do not fit so and the caller allows it, at what the room leaves above
        ! that part of them
        do itry = 1, 2
            frac = 1.
            if( itry == 2 ) frac = cache_least
            call self%charges(nlanes, part_cpu, part_gpu, master, s_part, s_master, frac, self%charged, self%charged_device, &
                &self%cache_limit, cache_spare, self%store_need, assembly)
            if( itry == 2 )then
                call self%grant_spare(self%headroom, nlanes, master, s_master, cache_spare, .true., l_host_kept, &
                    &self%charged, self%charged_device, cache)
                self%cache_limit = self%cache_limit + cache
            endif
            call self%grant_spare(self%headroom, nlanes, master, s_master, self%store_need, .false., l_host_kept, &
                &self%charged, self%charged_device, self%store)
            kept = self%store
            if( l_host_kept ) kept = self%charged - self%charged_device
            call self%charge_master(self%headroom, nlanes, self%charged, kept, master, s_master, self%charged_master, &
                &self%master_cache)
            avail  = self%headroom - self%charged_master
            l_fits = .not. (avail < 0 .or. self%charged > avail/nlanes .or. max(self%charged,self%charged_master) == huge(avail))
            if( l_fits .or. .not. present(cache_least) ) exit
        end do
        if( l_gpu )then
            ! every GPU lane's device share holds its charged device demand and its cache
            if( self%device_total / int(nlanes, int64) - reserve < self%charged_device )then
                self%status = PLAN_NO_MEMORY
                self%why    = 'the GPU does not hold '//int2str(nlanes)//' part(s) at once: a part is charged '// &
                    &gb(self%charged_device)//' GB of its memory beside a reserve of '//gb(reserve)//' GB, against '// &
                    &gb(self%device_total)//' GB'
                self%l_gpu  = .false.
                return
            endif
        endif
        if( .not. l_fits )then
            self%status = PLAN_NO_MEMORY
            self%why    = 'no layout of '//int2str(nlanes)//' lanes fits the headroom: a part is charged '// &
                &gb(self%charged)//' GB ('
            if( l_gpu )then
                self%why = self%why//part_gpu%largest_term(self%batch, self%team)
            else
                self%why = self%why//part_cpu%largest_term(self%batch, self%team)
            endif
            self%why = self%why//' the largest term) beside the master''s '//gb(self%charged_master)// &
                &' GB, against '//gb(self%headroom)//' GB'
            self%l_gpu = .false.
            return
        endif
        self%status    = PLAN_FITS
        self%why       = ''
        self%nlanes    = nlanes
        self%l_gpu     = l_gpu
        self%nadmitted = nlanes
        self%nparts    = RES_PARTS_PER_LANE * nlanes
        self%room      = avail - int(nlanes, int64) * self%charged
        if( l_gpu ) self%device_share = self%device_total / int(nlanes, int64) - reserve
    end subroutine new

    ! a plan that cannot be made, and why
    subroutine refuse( self, status, why )
        class(resource_plan), intent(inout) :: self
        integer,              intent(in)    :: status
        character(len=*),     intent(in)    :: why
        call self%kill
        self%exists = .true.
        self%status = status
        self%why    = why
    end subroutine refuse

    ! the lanes an iteration admits against the current headroom (host bytes) at its charged demands, never more than
    ! at the start; 0 when none fits even with an empty particle store (why_not says what one lane was charged).
    ! assembly: a state's assembly on a lane, where the lanes assemble. waiting: the waiting pool's credit in headroom
    integer function admit( self, headroom, part_cpu, part_gpu, master, s_part, s_master, assembly, waiting, cache_least, &
        &released )
        class(resource_plan),     intent(inout) :: self
        integer(int64),           intent(in)    :: headroom
        class(demand),            intent(in)    :: part_cpu, part_gpu, master
        real,                     intent(in)    :: s_part, s_master
        class(demand),  optional, intent(in)    :: assembly
        integer(int64), optional, intent(in)    :: waiting
        real,           optional, intent(in)    :: cache_least ! a lane is kept with this much of its cache, or its floor
        logical,        optional, intent(in)    :: released    ! a lane gives its part's memory back, all but its store
        integer(int64) :: charged, charged_master, charged_device, cache_limit, cache_spare, cache, master_cache, store, store_need, kept
        integer        :: itry
        logical        :: l_fits, l_host_kept
        real           :: frac
        self%headroom = headroom
        l_host_kept    = .true.
        if( present(released) ) l_host_kept = .not. released
        if( present(assembly) ) l_host_kept = .true.
        master_cache   = -1_int64
        store          = 0_int64
        charged        = 0_int64
        charged_master = 0_int64
        l_fits         = .false.
        admit = self%nlanes
        do while( admit > 0 )
            ! Only the full wave can reuse the whole pool. The survey cannot separate the idle lanes' share.
            if( admit < self%nlanes .and. present(waiting) )then
                self%headroom = max(0_int64, headroom - max(0_int64, waiting))
            endif
            ! the lanes' caches whole first; then, where the caller allows it, at what the room leaves above that part
            do itry = 1, 2
                frac = 1.
                if( itry == 2 ) frac = cache_least
                ! Fewer concurrent assemblies may each use a larger share of a unified device.
                call self%charges(admit, part_cpu, part_gpu, master, s_part, s_master, frac, charged, charged_device, &
                    &cache_limit, cache_spare, store_need, assembly)
                if( itry == 2 )then
                    call self%grant_spare(self%headroom, admit, master, s_master, cache_spare, .true., l_host_kept, &
                        &charged, charged_device, cache)
                    cache_limit = cache_limit + cache
                endif
                call self%grant_spare(self%headroom, admit, master, s_master, store_need, .false., l_host_kept, &
                    &charged, charged_device, store)
                ! between its parts a lane keeps its host bytes, or with released its particle store and what the
                ! idle lanes hold now
                kept = charged - charged_device
                if( .not. l_host_kept )then
                    kept = store
                    if( present(waiting) .and. admit == self%nlanes ) kept = kept + max(0_int64, waiting) / admit
                endif
                call self%charge_master(self%headroom, admit, charged, kept, master, s_master, charged_master, master_cache)
                if( self%headroom >= charged_master .and. max(charged,charged_master) < huge(headroom) )then
                    l_fits = charged <= (self%headroom-charged_master)/admit
                endif
                if( l_fits .or. .not. present(cache_least) ) exit
            end do
            if( l_fits ) exit
            admit = admit - 1
        end do
        self%nadmitted    = admit
        self%master_cache = master_cache
        self%room         = 0_int64
        if( admit < 1 )then
            ! what one lane was charged, for the caller's report
            self%why = 'no lane fits the headroom of '//gb(self%headroom)//' GB: a part is charged '//gb(charged)//' GB ('
            if( self%l_gpu )then
                self%why = self%why//part_gpu%largest_term(self%batch, self%team)
            else
                self%why = self%why//part_cpu%largest_term(self%batch, self%team)
            endif
            self%why = self%why//' the largest term) beside the master''s '//gb(charged_master)//' GB'
            return
        endif
        self%charged        = charged
        self%store          = store
        self%store_need     = store_need
        self%charged_master = charged_master
        self%charged_device = charged_device
        self%cache_limit    = cache_limit
        self%room           = self%headroom - charged_master - int(admit, int64) * charged
    end function admit

    ! The host bytes a part is charged at a batch of nptcls and nthr threads: its estimate without its spare terms, which
    ! take what its lane's share has beside this, and with l_shared, where the device's memory is the host's, its
    ! device demand and its cache limit: cache_limit where the plan set one, the cap of its device demand otherwise
    integer(int64) function part_charge_bytes( part, nptcls, nthr, s_part, l_shared, cache_limit ) result( charged )
        use simple_gpu_budget, only: gpu_cache_cap
        class(demand),            intent(in) :: part
        integer,                  intent(in) :: nptcls, nthr
        real,                     intent(in) :: s_part
        logical,                  intent(in) :: l_shared
        integer(int64), optional, intent(in) :: cache_limit
        integer(int64) :: dev, cache
        charged = byte_charge(s_part, part%host_bytes(nptcls, nthr) - part%spare_host_bytes())
        if( .not. l_shared ) return
        dev   = part%device_bytes(nptcls)
        cache = gpu_cache_cap(dev)
        if( present(cache_limit) )then
            if( cache_limit > 0_int64 ) cache = cache_limit
        endif
        charged = byte_sum(charged, byte_sum(byte_charge(s_part, dev), cache))
    end function part_charge_bytes

    ! A spare term of each of nlanes lanes, its particle store or with l_device its cache above the floor: what the
    ! headroom leaves beside their charged estimates and the master without its cache, up to need. A lane's spare
    ! terms come before the master's cache, and charged takes them in
    subroutine grant_spare( self, headroom, nlanes, master, s_master, need, l_device, l_host_kept, charged, charged_device, &
        &granted )
        class(resource_plan), intent(in)    :: self
        integer(int64),       intent(in)    :: headroom, need
        integer,              intent(in)    :: nlanes
        class(demand),        intent(in)    :: master
        real,                 intent(in)    :: s_master
        logical,              intent(in)    :: l_device
        logical,              intent(in)    :: l_host_kept ! a lane keeps its host bytes while the master has the device
        integer(int64),       intent(inout) :: charged, charged_device
        integer(int64),       intent(out)   :: granted
        integer(int64) :: least, unused, kept
        granted = 0_int64
        if( need < 1_int64 .or. nlanes < 1 .or. charged == huge(charged) ) return
        kept = 0_int64
        if( l_host_kept ) kept = charged - charged_device
        ! no headroom leaves the master's cache nothing
        call self%charge_master(0_int64, nlanes, charged, kept, master, s_master, least, unused)
        if( least == huge(least) .or. least > headroom ) return
        granted = max(0_int64, min(need, (headroom - least) / int(nlanes, int64) - charged))
        charged = charged + granted
        if( l_device ) charged_device = charged_device + granted
    end subroutine grant_spare

    ! The charged estimates at the route, batch and team chosen, one evaluation for the start and its admissions: a
    ! lane's host bytes, on the GPU with its device demand and cache limit where the memory is shared. Where the
    ! nlanes lanes assemble (assembly), a lane's charge is the larger of its part and its assembly: the assembly's
    ! host bytes and, where the memory is shared, an even part of what the lanes at once take of their device shares
    subroutine charges( self, nlanes, part_cpu, part_gpu, master, s_part, s_master, cache_frac, charged, charged_device, &
        &cache_limit, cache_spare, store_need, assembly )
        use simple_gpu_budget, only: gpu_cache_cap, gpu_share_bytes
        class(resource_plan),    intent(in)  :: self
        integer,                 intent(in)  :: nlanes
        class(demand),           intent(in)  :: part_cpu, part_gpu, master
        real,                    intent(in)  :: s_part, s_master
        real,                    intent(in)  :: cache_frac  ! the least of a lane's cache that is charged, of its cap
        integer(int64),          intent(out) :: charged, charged_device, cache_limit
        integer(int64),          intent(out) :: cache_spare ! of a lane's cache, what is not charged: granted from the room
        integer(int64),          intent(out) :: store_need  ! the part's spare host bytes, charged: its particle store whole
        class(demand), optional, intent(in)  :: assembly
        integer(int64) :: dev_part, asm, dev_asm
        integer        :: concurrent
        charged_device = 0_int64
        cache_limit    = 0_int64
        cache_spare    = 0_int64
        store_need     = byte_charge(s_part, merge(part_gpu%spare_host_bytes(), part_cpu%spare_host_bytes(), self%l_gpu))
        if( self%l_gpu )then
            dev_part       = part_gpu%device_bytes(self%batch)
            cache_limit    = gpu_cache_cap(dev_part)
            ! where the memory is shared a cache above its floor (the cap of no demand) may be left to the room
            if( self%l_shared .and. cache_frac < 1. )then
                cache_spare = cache_limit - max(gpu_cache_cap(0_int64), int(real(cache_frac, real64) * real(cache_limit, real64), int64))
                cache_limit = cache_limit - cache_spare
            endif
            charged_device = byte_sum(byte_charge(s_part, dev_part), cache_limit)
            charged        = part_charge_bytes(part_gpu, self%batch, self%team, s_part, self%l_shared, cache_limit)
        else
            charged = part_charge_bytes(part_cpu, self%batch, self%team, s_part, .false.)
        endif
        if( .not. present(assembly) ) return
        if( self%at_once < 1 .or. nlanes < 1 ) return
        asm = byte_charge(s_master, assembly%host_bytes(0, self%team))
        if( self%l_shared )then
            ! a lane's pass takes no more of the device than its share among those that assemble at once
            concurrent = min(nlanes, self%at_once)
            dev_asm = min(byte_charge(s_master, assembly%device_bytes(0)), gpu_share_bytes(self%device_total, concurrent, .true.))
            asm = byte_sum(asm, (int(concurrent,int64)*dev_asm + int(nlanes-1,int64))/nlanes)
        endif
        charged = max(charged, asm)
    end subroutine charges

    ! What the master is charged beside nlanes lanes of charged bytes each: its host bytes and, where the memory is
    ! shared, what its device steps take beyond what the lanes give back. The two never work at once: a lane holds kept
    ! bytes while the master has the device. cache: the spare bytes of the master's device steps, what the headroom
    ! leaves up to all of them, which its pass takes as its limit; -1 (no limit) where the device has its own memory
    subroutine charge_master( self, headroom, nlanes, charged, kept, master, s_master, charged_master, cache )
        class(resource_plan), intent(in)  :: self
        integer(int64),       intent(in)  :: headroom, charged, kept
        integer,              intent(in)  :: nlanes
        class(demand),        intent(in)  :: master
        real,                 intent(in)  :: s_master
        integer(int64),       intent(out) :: charged_master, cache
        integer(int64) :: need, lanes, lanes_kept, taken
        charged_master = byte_charge(s_master, master%host_bytes(self%master_batch, self%ncores))
        cache          = -1_int64
        if( .not. self%l_unified ) return
        need       = byte_charge(s_master, master%device_bytes(self%master_batch) - master%spare_bytes())
        lanes      = byte_product(charged, int(nlanes, int64))
        lanes_kept = byte_product(max(0_int64, min(kept, charged)), int(nlanes, int64))
        ! while the master holds the device: its own bytes and what the lanes keep; a saturated sum leaves the cache
        ! nothing
        taken = lanes
        if( lanes < huge(lanes) ) taken = byte_sum(byte_sum(charged_master, lanes_kept), need)
        cache = max(0_int64, min(master%spare_bytes(), headroom - taken))
        if( lanes < huge(lanes) ) charged_master = byte_sum(charged_master, max(0_int64, byte_sum(need, cache) - (lanes - lanes_kept)))
    end subroutine charge_master

    logical function fits( self )
        class(resource_plan), intent(in) :: self
        fits = self%status == PLAN_FITS
    end function fits

    function why_not( self ) result( why )
        class(resource_plan), intent(in) :: self
        character(len=:), allocatable :: why
        why = ''
        if( allocated(self%why) ) why = self%why
    end function why_not

    integer function lanes( self )
        class(resource_plan), intent(in) :: self
        lanes = self%nlanes
    end function lanes

    ! the lanes on the GPU: every lane or none
    integer function gpu_lanes( self )
        class(resource_plan), intent(in) :: self
        gpu_lanes = merge(self%nlanes, 0, self%l_gpu)
    end function gpu_lanes

    integer function admitted( self )
        class(resource_plan), intent(in) :: self
        admitted = self%nadmitted
    end function admitted

    integer function parts( self )
        class(resource_plan), intent(in) :: self
        parts = self%nparts
    end function parts

    integer function lane_threads( self )
        class(resource_plan), intent(in) :: self
        lane_threads = self%team
    end function lane_threads

    ! the master's threads: every core of the allowance (it computes only while no lane does)
    integer function master_threads( self )
        class(resource_plan), intent(in) :: self
        master_threads = self%ncores
    end function master_threads

    ! The headroom used in the most recent admission, including a failed attempt at one lane.
    integer(int64) function headroom_bytes( self )
        class(resource_plan), intent(in) :: self
        headroom_bytes = self%headroom
    end function headroom_bytes

    ! a lane's host bytes: its charged estimate and an even share of what the plan leaves, less its part of the exchange
    integer(int64) function lane_host_bytes( self )
        class(resource_plan), intent(in) :: self
        lane_host_bytes = 0_int64
        if( self%nadmitted < 1 ) return
        lane_host_bytes = self%charged + max(0_int64, self%room - self%exchange) / int(self%nadmitted, int64)
    end function lane_host_bytes

    ! the most a lane's particle store takes: what it is granted and its share of what the plan leaves; the lane's whole
    ! host share where the demand names no store
    integer(int64) function lane_store_bytes( self )
        class(resource_plan), intent(in) :: self
        lane_store_bytes = self%lane_host_bytes()
        if( self%nadmitted < 1 .or. self%store_need < 1_int64 ) return
        lane_store_bytes = self%store + max(0_int64, self%room - self%exchange) / int(self%nadmitted, int64)
    end function lane_store_bytes

    ! whether a lane's store holds every particle of its part
    logical function store_whole( self )
        class(resource_plan), intent(in) :: self
        store_whole = self%store >= self%store_need
    end function store_whole

    ! the host bytes beside the admitted lanes' and the master's charged estimates that a shared exchange may take
    ! without displacing a lane, on the headroom of the last admission
    pure integer(int64) function exchange_room( self )
        class(resource_plan), intent(in) :: self
        exchange_room = 0_int64
        if( self%status /= PLAN_FITS ) return
        exchange_room = self%room
    end function exchange_room

    ! the plan holds a shared exchange of nbytes instead of the one it held (0: none), which its room holds: each
    ! lane's share gives up an even part of it, its charged estimate untouched; .false. (nothing changed) otherwise
    logical function hold_exchange( self, nbytes ) result( l_held )
        class(resource_plan), intent(inout) :: self
        integer(int64),       intent(in)    :: nbytes
        l_held = .false.
        if( nbytes < 0_int64 .or. nbytes > self%exchange_room() .or. self%nlanes < 1 ) return
        self%exchange = nbytes
        l_held = .true.
    end function hold_exchange

    ! the MLX cache limit of the master's device steps; -1 where the plan sets none
    integer(int64) function master_cache_bytes( self )
        class(resource_plan), intent(in) :: self
        master_cache_bytes = self%master_cache
    end function master_cache_bytes

    ! a GPU lane's device bytes
    integer(int64) function lane_device_bytes( self )
        class(resource_plan), intent(in) :: self
        lane_device_bytes = self%device_share
    end function lane_device_bytes

    integer function batch_size( self )
        class(resource_plan), intent(in) :: self
        batch_size = self%batch
    end function batch_size

    ! whether the lanes run on the GPU
    logical function on_gpu( self )
        class(resource_plan), intent(in) :: self
        on_gpu = self%l_gpu
    end function on_gpu

    ! whether the GPU's memory is the host's
    logical function shares_host( self )
        class(resource_plan), intent(in) :: self
        shares_host = self%l_unified
    end function shares_host

    ! the lanes that assemble a state each at once; 0 where the master assembles
    integer function assembling( self )
        class(resource_plan), intent(in) :: self
        assembling = self%at_once
    end function assembling

    ! the allocation record of every part; on the GPU it names the lanes admitted, which share the device
    subroutine allocation( self, rec )
        class(resource_plan),     intent(in)    :: self
        class(allocation_record), intent(inout) :: rec
        if( self%l_gpu )then
            call rec%new(.true., self%team, self%lane_host_bytes(), self%lane_store_bytes(), self%device_share, &
                &self%cache_limit, self%nadmitted, self%batch)
        else
            call rec%new(.false., self%team, self%lane_host_bytes(), self%lane_store_bytes(), 0_int64, 0_int64, 0, self%batch)
        endif
    end subroutine allocation

    ! the lane table of the controller: the lanes, their team and the allocation record, the admitted ones taking parts
    subroutine fill_lanes( self, table )
        use simple_qsys_lanes, only: qsys_lanes
        class(resource_plan), intent(in)    :: self
        class(qsys_lanes),    intent(inout) :: table
        type(allocation_record) :: rec
        call self%allocation(rec)
        call table%new(self%nlanes, self%team, rec%to_text())
        call table%set_admitted(self%nadmitted)
        call rec%kill
    end subroutine fill_lanes

    ! the plan in one line, without its label: lanes x team, the parts, the admitted ones, host and device memory
    function describe( self ) result( line )
        use simple_string_utils, only: int2str
        class(resource_plan), intent(in) :: self
        character(len=:), allocatable :: line
        line = int2str(self%nlanes)//'x'//int2str(self%team)// &
            &merge(' GPU', ' CPU', self%l_gpu)//', parts '//int2str(self%nparts)//', admitted '// &
            &int2str(self%nadmitted)//', host '//gb(self%charged_master + int(self%nadmitted, int64) * self%charged)//'/'// &
            &gb(self%headroom)//' GB, device '//gb(max(self%serial_peak, int(self%nadmitted,int64)*self%charged_device))// &
            &'/'//gb(self%device_total)//' GB'
        if( self%at_once > 0 )then
            line = line//', assembly on '//int2str(min(self%at_once, self%nadmitted))//' lane(s) at once'
        else
            line = line//', assembly by the master'
        endif
        if( self%exchange > 0_int64 ) line = line//', exchange '//gb(self%exchange)//' GB in shared memory'
        if( self%store_need > 0_int64 ) line = line//', particle store '//gb(self%store)//'/'//gb(self%store_need)// &
            &' GB a lane'
    end function describe

    subroutine kill( self )
        class(resource_plan), intent(inout) :: self
        if( allocated(self%why) ) deallocate(self%why)
        self%room           = 0
        self%device_share   = 0
        self%cache_limit    = 0
        self%charged        = 0
        self%store          = 0
        self%store_need     = 0
        self%charged_master = 0
        self%master_cache   = -1
        self%charged_device = 0
        self%device_total   = 0
        self%headroom       = 0
        self%exchange       = 0
        self%nlanes         = 0
        self%l_gpu          = .false.
        self%nadmitted      = 0
        self%nparts         = 0
        self%team           = 0
        self%ncores         = 0
        self%batch          = 0
        self%master_batch   = 0
        self%at_once        = 0
        self%status         = PLAN_NO_CORES
        self%l_shared       = .false.
        self%l_unified      = .false.
        self%serial_peak    = 0
        self%l_team_given   = .false.
        self%exists         = .false.
    end subroutine kill

    ! The carrier of a producing pass's exchange, chosen once after admission: shared memory only for resident lanes
    ! (l_resident), an operation repeated within the run (l_repeated) and nbytes that the room holds; files otherwise
    pure logical function exchange_in_memory( nbytes, room, l_resident, l_repeated )
        integer(int64), intent(in) :: nbytes, room
        logical,        intent(in) :: l_resident, l_repeated
        exchange_in_memory = l_resident .and. l_repeated .and. nbytes > 0_int64 .and. nbytes <= room
    end function exchange_in_memory

    ! The carrier of a producing pass's exchange of nbytes, after the admission: shared memory, the backing qenv's
    ! resident lanes share, where exchange_in_memory holds at room (the host bytes beside the admitted lanes and the
    ! master) and l_repeated (the pass repeats within the run), or where the pool holds a backing of nbytes from an
    ! earlier pass; files (a null backing) otherwise. A planned layout's plan holds the backing beside its lanes; where
    ! this admission left it no room for a backing an earlier pass made, the pass takes files. One log line says which
    subroutine choose_exchange_carrier( qenv, nbytes, room, l_repeated, backing, plan )
        use simple_defs,              only: logfhandle
        use simple_qsys_env,          only: qsys_env
        use simple_shared_memory,     only: shared_memory
        use simple_qsys_process_pool, only: process_pool_exchange_bytes
        use simple_string_utils,      only: log_item, fmt_dec
        class(qsys_env),                intent(inout) :: qenv
        integer(int64),                 intent(in)    :: nbytes, room
        logical,                        intent(in)    :: l_repeated
        type(shared_memory),  pointer,  intent(out)   :: backing
        class(resource_plan), optional, intent(inout) :: plan
        logical :: l_lanes, l_held
        backing => null()
        l_lanes = qenv%runs_resident()
        ! the backing an earlier pass of the run left in the pool takes no more memory: it stays the carrier
        l_held  = process_pool_exchange_bytes() == nbytes
        if( l_held .or. exchange_in_memory(nbytes, room, l_lanes, l_repeated) ) backing => qenv%exchange_backing(nbytes)
        if( present(plan) )then
            if( .not. plan%hold_exchange(merge(nbytes, 0_int64, associated(backing))) )then
                backing => null()
                l_held  =  plan%hold_exchange(0_int64)
            endif
        endif
        ! files: the memory of a backing the pass does not use goes back to the node
        if( .not. associated(backing) ) call qenv%release_exchange_backing()
        write(logfhandle,'(A)') log_item('PART EXCHANGE', trim(merge('shared memory', 'files        ', associated(backing)))//&
            &': '//fmt_dec(real(nbytes) / 1.e9, 2)//' GB of contributions, room '//fmt_dec(real(room) / 1.e9, 2)//&
            &' GB, resident lanes '//trim(merge('yes', 'no ', l_lanes))//', repeated '//trim(merge('yes', 'no ', l_repeated)))
    end subroutine choose_exchange_carrier

    ! a master's command line under nparts=0: the parts are estimated and one lane runs each, so ncunits, which
    ! says how many given parts run at once, is refused; nthr and mlx are taken as given
    subroutine check_plan_keys( cline )
        class(cmdline), intent(in) :: cline
        if( .not. cline%defined('nparts') ) return
        if( cline%get_iarg('nparts') /= 0 ) return
        if( cline%defined('ncunits') ) THROW_HARD('nparts=0 estimates the parts and runs them all at once: leave ncunits out')
    end subroutine check_plan_keys

    ! bytes in GB of 10^9, one decimal
    function gb( nbytes ) result( str )
        integer(int64), intent(in) :: nbytes
        character(len=:), allocatable :: str
        character(len=16) :: buf
        write(buf,'(f0.1)') real(nbytes, real64) / 1.d9
        str = trim(buf)
        if( str(1:1) == '.' ) str = '0'//str
    end function gb

end module simple_resource_plan
