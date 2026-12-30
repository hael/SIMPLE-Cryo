!@descr: continuous function optimisation by differential evolution, in a form that can be resumed
! An evolution hands out what is to be scored, first its members and then its trials a block at a time, and takes
! back the costs, so that several evolutions can be scored together; minimize is that loop on the scalar cost.
module simple_opt_de
use simple_core_module_api
use simple_optimizer, only: optimizer
use simple_opt_spec,  only: opt_spec
use simple_rnd,       only: rnd_key, rnd_keyed, rnd_keyed_int
implicit none

public :: opt_de
private
#include "simple_local_flags.inc"

integer, parameter :: N_COMMON = 100, N_GENERAL = 136,    N_VALLEY = 126,    N_MULTIMODAL = 103,    N_FLAT = 106
real,    parameter :: F_COMMON = 0.5, F_GENERAL = 0.2790, F_VALLEY = 0.4027, F_MULTIMODAL = 0.3976, F_FLAT = 0.5860
real,    parameter :: X_COMMON = 0.5, X_GENERAL = 0.9813, X_VALLEY = 0.9211, X_MULTIMODAL = 0.9794, X_FLAT = 0.3345
! what an evolution hands out next
integer, parameter :: DE_NOTHING = 0, DE_MEMBERS = 1, DE_TRIALS = 2

type, extends(optimizer) :: opt_de
    private
    real,    allocatable :: pop(:,:)               ! solution vector population
    real,    allocatable :: costs(:)               ! costs
    real,    allocatable :: trials(:,:)            ! the block of trials handed out
    integer, allocatable :: members(:)             ! the member each of them replaces when it is no worse
    integer              :: best                   ! index of best population member
    integer              :: worst                  ! index of worst population member
    integer              :: stage   = DE_NOTHING   ! what advance hands out next
    integer              :: nout    = 0            ! trials handed out, their costs awaited
    integer              :: ntrials = 0            ! trials scored
    integer              :: ndraws  = 0            ! keyed draws taken
    real                 :: F       = F_MULTIMODAL ! amplification factor
    real                 :: CR      = X_MULTIMODAL ! cross-over rate
    logical              :: exists  = .false.      ! to indicate existence
  contains
    procedure          :: new      => new_de
    procedure          :: begin
    procedure          :: advance
    procedure          :: supply
    procedure          :: get_best
    procedure          :: minimize => de_minimize
    procedure          :: kill     => kill_de
    procedure, private :: draw
    procedure, private :: draw_int
end type opt_de

contains

    ! is a constructor
    subroutine new_de( self, spec )
        class(opt_de),   intent(inout) :: self ! instance
        class(opt_spec), intent(inout) :: spec ! specification
        integer :: npop_mode
        ! destruct if exists
        call self%kill
        ! adjust control parameters according to mode
        select case(trim(spec%str_mode))
            case('general')
                npop_mode = N_GENERAL
                self%F    = F_GENERAL
                self%CR   = X_GENERAL
            case('valley')
                npop_mode = N_VALLEY
                self%F    = F_VALLEY
                self%CR   = X_VALLEY
            case('multimodal')
                npop_mode = N_MULTIMODAL
                self%F    = F_MULTIMODAL
                self%CR   = X_MULTIMODAL
            case('flat')
                npop_mode = N_FLAT
                self%F    = F_FLAT
                self%CR   = X_FLAT
            case DEFAULT
                npop_mode = N_GENERAL
                self%F    = F_GENERAL
                self%CR   = X_GENERAL
        end select
        ! the npop given to specify, else the mode's
        if( spec%npop < 1 ) spec%npop = npop_mode
        ! allocate
        allocate(self%pop(spec%ndim,spec%npop), self%costs(spec%npop), self%trials(spec%ndim,spec%nblock), self%members(spec%nblock))
        self%stage  = DE_NOTHING
        self%exists = .true. ! indicates existence
        if( spec%DEBUG ) write(logfhandle,*) 'created new differential evolution population'
    end subroutine new_de

    ! is the differential evolution minimization routine: the loop over the resumable form, on the scalar cost
    subroutine de_minimize( self, spec, fun_self, lowest_cost )
        class(opt_de),   intent(inout) :: self        ! instance
        class(opt_spec), intent(inout) :: spec        ! specification
        class(*),        intent(inout) :: fun_self    ! self-pointer for cost function
        real,            intent(out)   :: lowest_cost ! lowest cost
        real    :: vecs(spec%ndim,max(spec%npop,spec%nblock)), costs(max(spec%npop,spec%nblock))
        integer :: i, n
        if( .not. associated(spec%costfun) )then
            THROW_HARD('cost function not associated in opt_spec; de_minimize')
        endif
        call self%begin(spec)
        do
            n = self%advance(spec, vecs)
            if( n == 0 ) exit
            do i = 1,n
                costs(i) = spec%costfun(fun_self, vecs(:,i), spec%ndim)
            end do
            call self%supply(spec, costs(:n))
        end do
        call self%get_best(spec%x, lowest_cost)
    end subroutine de_minimize

    ! Starts an evolution: the population drawn in the box, the start (unless nostart) in place of its first member
    subroutine begin( self, spec )
        class(opt_de),   intent(inout) :: self
        class(opt_spec), intent(inout) :: spec
        real    :: L
        integer :: i, j
        spec%nevals  = 0
        self%ndraws  = 0
        self%ntrials = 0
        self%nout    = 0
        do i=1,spec%npop
            do j=1,spec%ndim
                L = spec%limits(j,2) - spec%limits(j,1)
                self%pop(j,i) = spec%limits(j,1) + self%draw(spec) * L
            end do
        end do
        if( .not. spec%nostart ) self%pop(:,1) = spec%x
        self%stage = DE_MEMBERS
    end subroutine begin

    ! Hands out the n vectors to score next, vecs(:,1:n): the members, then a block of trials built from the
    ! population as it stands, at most nblock and no more than the budget of maxits trials leaves; 0 when the
    ! evolution has stopped. vecs holds the larger of npop and nblock vectors.
    integer function advance( self, spec, vecs ) result( n )
        class(opt_de),   intent(inout) :: self
        class(opt_spec), intent(inout) :: spec
        real,            intent(inout) :: vecs(:,:)
        integer :: ab(2), i, k, jrand
        logical :: mutate
        n = 0
        select case(self%stage)
            case(DE_MEMBERS)
                n = spec%npop
                vecs(:,1:n) = self%pop
            case(DE_TRIALS)
                n = min(spec%nblock, spec%maxits - self%ntrials)
                do k = 1,n
                    ! select solution to modify
                    self%members(k) = self%draw_int(spec, spec%npop)
                    ! select random disjoint pair
                    ab(1) = self%draw_int(spec, spec%npop)
                    ab(2) = self%draw_int(spec, spec%npop)
                    do while( ab(1) == ab(2) )
                        ab(2) = self%draw_int(spec, spec%npop)
                    end do
                    ! the component that is always mutated, so that the trial differs from its member
                    jrand = self%draw_int(spec, spec%ndim)
                    do i=1,spec%ndim
                        ! that component takes no draw
                        mutate = i == jrand
                        if( .not. mutate ) mutate = self%draw(spec) <= self%CR
                        if( mutate )then
                            self%trials(i,k) = self%pop(i,self%best) + self%F * (self%pop(i,ab(1)) - self%pop(i,ab(2)))
                        else
                            self%trials(i,k) = self%pop(i,self%members(k))
                        endif
                        ! enforce limits
                        self%trials(i,k) = min(spec%limits(i,2),self%trials(i,k))
                        self%trials(i,k) = max(spec%limits(i,1),self%trials(i,k))
                    end do
                end do
                vecs(:,1:n) = self%trials(:,1:n)
                self%nout   = n
        end select
    end function advance

    ! Takes the costs of what advance handed out, in its order. A trial replaces its member when it is no worse,
    ! and the best moves when the trial is no worse; the tolerance is tested after the block.
    subroutine supply( self, spec, costs )
        class(opt_de),   intent(inout) :: self
        class(opt_spec), intent(inout) :: spec
        real,            intent(in)    :: costs(:)
        real    :: rtol
        integer :: k, X
        select case(self%stage)
            case(DE_MEMBERS)
                self%costs = costs(1:spec%npop)
                self%best  = minloc(self%costs, dim=1)
                self%worst = maxloc(self%costs, dim=1)
                self%stage = merge(DE_TRIALS, DE_NOTHING, spec%maxits > 0)
            case(DE_TRIALS)
                do k = 1,self%nout
                    X = self%members(k)
                    if( costs(k) <= self%costs(X) )then
                        self%pop(:,X) = self%trials(:,k)
                        self%costs(X) = costs(k)
                        ! update global best if needed
                        if( costs(k) <= self%costs(self%best) ) self%best = X
                        ! the worst member improved: find the new worst (a rejected trial changes no member)
                        if( X == self%worst ) self%worst = maxloc(self%costs, dim=1)
                    endif
                end do
                self%ntrials = self%ntrials + self%nout
                ! relative tolerance
                rtol = 2.0 * abs(self%costs(self%best) - self%costs(self%worst)) / &
                       &(abs(self%costs(self%best)) + abs(self%costs(self%worst)) + TINY)
                if( rtol <= spec%ftol .or. self%ntrials >= spec%maxits ) self%stage = DE_NOTHING
            case DEFAULT
                THROW_HARD('no costs are awaited; supply')
        end select
        spec%nevals = spec%nevals + size(costs)
    end subroutine supply

    ! the best member and its cost
    subroutine get_best( self, x, cost )
        class(opt_de), intent(in)  :: self
        real,          intent(out) :: x(:), cost
        x    = self%pop(:,self%best)
        cost = self%costs(self%best)
    end subroutine get_best

    ! A uniform variate in [0,1]: the stream's, or with a key in the specification the draw of the next ordinal
    real function draw( self, spec )
        class(opt_de),   intent(inout) :: self
        class(opt_spec), intent(in)    :: spec
        type(rnd_key) :: key
        if( spec%keyed )then
            self%ndraws = self%ndraws + 1
            key         = spec%draw_key
            key%ordinal = self%ndraws
            draw        = real(rnd_keyed(key))
        else
            draw = ran3()
        endif
    end function draw

    ! a uniform integer in 1..n, from the stream or the key as draw
    integer function draw_int( self, spec, n )
        class(opt_de),   intent(inout) :: self
        class(opt_spec), intent(in)    :: spec
        integer,         intent(in)    :: n
        type(rnd_key) :: key
        if( spec%keyed )then
            self%ndraws = self%ndraws + 1
            key         = spec%draw_key
            key%ordinal = self%ndraws
            draw_int    = rnd_keyed_int(key, n)
        else
            draw_int = irnd_uni(n)
        endif
    end function draw_int

    ! is a destructor
    subroutine kill_de( self )
        class(opt_de), intent(inout) :: self ! instance
        if( self%exists )then
            deallocate(self%pop, self%costs, self%trials, self%members)
            self%exists = .false.
        endif
    end subroutine kill_de

end module simple_opt_de
