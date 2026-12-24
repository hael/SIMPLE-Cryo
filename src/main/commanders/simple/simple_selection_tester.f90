!@descr: unit tests of prg=selection state=X and states=X,Y: the project left holds those alone, pruned, as state 1
! A twelve-particle, three-stack, three-state fixture with a map and an FSC per state; stack 3 has no particle of
! the selected state. The kept rows are written out by hand below.
module simple_selection_tester
use simple_test_utils,     only: assert_true, assert_false, assert_int, assert_string_eq, enter_fixture, leave_fixture, tests_failed
use simple_string,         only: string
use simple_forked_process, only: forked_process, FORK_STATUS_FAILED
use simple_sp_project,     only: sp_project
use simple_fileio,         only: filepath
use simple_syslib,         only: file_exists
implicit none
private
public :: run_all_selection_tests

integer,          parameter :: NPTCLS         = 12
integer,          parameter :: NSTKS          = 3
integer,          parameter :: NPERSTK        = 4
integer,          parameter :: NSTATES        = 3
integer,          parameter :: SELECTED       = 2
integer,          parameter :: ABSENT         = 4
integer,          parameter :: LABELS(NPTCLS) = [1,2,2,3, 2,1,3,2, 3,1,1,3]
integer,          parameter :: NMERGED        = 8  ! rows of states 1 and 2
integer,          parameter :: KEPT(4)        = [2,3,5,8]
integer,          parameter :: KEPT_STK(4)    = [1,1,2,2]
integer,          parameter :: KEPT_INDSTK(4) = [2,3,1,4]
integer,          parameter :: BOX            = 32 ! parameters refuses a box under 26
real,             parameter :: SMPD           = 2.0
character(len=*), parameter :: INPUT_NAME     = 'selection_input.simple'
character(len=*), parameter :: OUTPUT_DIR     = '1_selection'

! selects a state no particle has, or merges two such states, which must stop
type, extends(forked_process) :: absent_state_selector
    type(string) :: projfile
    logical      :: merged = .false.
  contains
    procedure :: execute => select_absent_state
end type absent_state_selector

contains

    subroutine run_all_selection_tests()
        write(*,'(A)') '**** running all selection tests ****'
        call test_state('ptcl3D', '',   nupdated=NPTCLS)
        call test_state('ptcl2D', '',   nupdated=NPTCLS)
        call test_state('ptcl3D', 'no', nupdated=NPTCLS)
        ! no update history: the labels alone decide; with one, a row never updated has no assigned state
        call test_state('ptcl3D', '',   nupdated=0)
        call test_state('ptcl3D', '',   nupdated=KEPT(4) - 1)
        call test_merged_states('')
        call test_merged_states('no')
        call test_random_sample
        call test_absent_state
    end subroutine run_all_selection_tests

    ! state=SELECTED on the segment oritype; prune is left out when blank. Rows 1..nupdated have an update history
    subroutine test_state( oritype, prune, nupdated )
        character(len=*), intent(in) :: oritype, prune
        integer,          intent(in) :: nupdated
        class(sp_project), allocatable :: proj
        type(string) :: cwd_saved, root
        integer      :: nfail0, nkept, i, row
        write(*,'(A,I0)') 'test_state, oritype='//oritype//' prune='//prune//' rows updated: ', nupdated
        nfail0 = tests_failed
        call enter_fixture('selection_state', cwd_saved, root)
        call make_fixture(filepath(root, INPUT_NAME), nupdated)
        call run_selection(filepath(root, INPUT_NAME), oritype, SELECTED, prune, nran=0)
        allocate(proj)
        call read_output(root, proj)
        nkept = size(KEPT)
        if( nupdated > 0 ) nkept = count(KEPT <= nupdated)
        if( prune == 'no' )then
            call assert_int(NPTCLS, proj%os_ptcl3D%get_noris(), 'prune=no keeps every row')
            call assert_int(NSTKS,  proj%os_stk%get_noris(),    'prune=no keeps every stack')
        else
            call assert_int(nkept, proj%os_ptcl2D%get_noris(), 'ptcl2D holds the selected state alone')
            call assert_int(nkept, proj%os_ptcl3D%get_noris(), 'ptcl3D holds the selected state alone')
            call assert_int(2,     proj%os_stk%get_noris(),    'a stack without a selected particle is dropped')
        endif
        if( tests_failed == nfail0 )then
            do i = 1,nkept
                row = i
                if( prune == 'no' ) row = KEPT(i)
                call assert_int(1, proj%os_ptcl2D%get_state(row), 'ptcl2D: the selected state is state 1')
                call assert_int(1, proj%os_ptcl3D%get_state(row), 'ptcl3D: the selected state is state 1')
                call assert_int(KEPT_STK(i),    proj%os_ptcl3D%get_int(row, 'stkind'), 'the row is in its stack')
                call assert_int(KEPT_INDSTK(i), proj%os_ptcl3D%get_int(row, 'indstk'), 'the row keeps its image')
            enddo
            call assert_int(nkept, count(proj%os_ptcl3D%get_all_asint('state') == 1), 'state 1 is the selection')
            call assert_int(nkept, count(proj%os_ptcl3D%get_all_asint('state') >  0), 'no other label is left')
        endif
        if( oritype == 'ptcl3D' ) call assert_artifacts(proj)
        call proj%kill
        deallocate(proj)
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_state

    ! states=1,2 merges the two: their rows are state 1, and no state's map or FSC describes the merged set
    subroutine test_merged_states( prune )
        character(len=*), intent(in) :: prune
        class(sp_project), allocatable :: proj
        type(string) :: cwd_saved, root
        integer      :: nfail0, nrows
        write(*,'(A)') 'test_merged_states, prune='//prune
        nfail0 = tests_failed
        call enter_fixture('selection_states', cwd_saved, root)
        call make_fixture(filepath(root, INPUT_NAME), NPTCLS)
        call run_selection(filepath(root, INPUT_NAME), 'ptcl3D', 0, prune, nran=0, states='1,2')
        allocate(proj)
        call read_output(root, proj)
        nrows = NMERGED
        if( prune == 'no' ) nrows = NPTCLS
        call assert_int(nrows,   proj%os_ptcl2D%get_noris(), 'ptcl2D rows left by states=')
        call assert_int(nrows,   proj%os_ptcl3D%get_noris(), 'ptcl3D rows left by states=')
        call assert_int(NMERGED, count(proj%os_ptcl2D%get_all_asint('state') == 1), 'ptcl2D: the merged states are state 1')
        call assert_int(NMERGED, count(proj%os_ptcl3D%get_all_asint('state') == 1), 'ptcl3D: the merged states are state 1')
        call assert_int(NMERGED, count(proj%os_ptcl3D%get_all_asint('state') >  0), 'states=: no other label is left')
        call assert_int(0, proj%os_out%get_noris(), 'states=: no map or FSC is registered')
        call proj%kill
        deallocate(proj)
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_merged_states

    ! nran= draws from the state and marks the draw: it prunes on request only
    subroutine test_random_sample()
        class(sp_project), allocatable :: proj
        type(string) :: cwd_saved, root
        integer      :: nfail0
        write(*,'(A)') 'test_random_sample'
        nfail0 = tests_failed
        call enter_fixture('selection_nran', cwd_saved, root)
        call make_fixture(filepath(root, INPUT_NAME), NPTCLS)
        call run_selection(filepath(root, INPUT_NAME), 'ptcl3D', SELECTED, '', nran=2)
        allocate(proj)
        call read_output(root, proj)
        call assert_int(NPTCLS, proj%os_ptcl3D%get_noris(), 'a random sample keeps every row')
        call assert_int(2, count(proj%os_ptcl3D%get_all_asint('state') == 1), 'and marks as many as asked for')
        call proj%kill
        deallocate(proj)
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_random_sample

    subroutine test_absent_state()
        class(sp_project), allocatable :: proj
        type(absent_state_selector) :: selector
        type(string)                :: cwd_saved, root
        integer                     :: nfail0
        write(*,'(A)') 'test_absent_state'
        nfail0 = tests_failed
        call enter_fixture('selection_absent', cwd_saved, root)
        call make_fixture(filepath(root, INPUT_NAME), NPTCLS)
        selector%projfile = filepath(root, INPUT_NAME)
        call selector%start(name=string('selection_absent_state'))
        call selector%await_final_status()
        call assert_int(FORK_STATUS_FAILED, selector%status(), 'a state without particles stops the program')
        call selector%destroy
        ! particles in states 0 and 3 only, so that states 1 and 2 are within the labels' range and empty
        allocate(proj)
        call proj%read(selector%projfile)
        call proj%os_ptcl3D%set_all2single('state', NSTATES)
        call proj%os_ptcl3D%set_state(1, 0)
        call proj%write(selector%projfile)
        call proj%kill
        deallocate(proj)
        selector%merged = .true.
        call selector%start(name=string('selection_absent_states'))
        call selector%await_final_status()
        call assert_int(FORK_STATUS_FAILED, selector%status(), 'merged states without particles stop the program')
        call selector%destroy
        call leave_fixture(cwd_saved, root, nfail0)
    end subroutine test_absent_state

    subroutine select_absent_state( self, cline )
        use simple_cmdline, only: cmdline
        class(absent_state_selector), intent(inout) :: self
        class(cmdline),               intent(inout) :: cline
        if( self%merged )then
            call run_selection(self%projfile, 'ptcl3D', 0, '', nran=0, states='1,2')
        else
            call run_selection(self%projfile, 'ptcl3D', ABSENT, '', nran=0)
        endif
    end subroutine select_absent_state

    ! ---- helpers ------------------------------------------------------------

    ! the map and FSC of the selected state are those of state 1, and no other state's are registered
    subroutine assert_artifacts( proj )
        class(sp_project), intent(inout) :: proj
        integer :: state
        do state = 2,NSTATES
            call assert_false(proj%isthere_in_osout('vol', state), 'no map of an earlier state label')
            call assert_false(proj%isthere_in_osout('fsc', state), 'no FSC of an earlier state label')
        enddo
        call assert_registered('vol', 'vol_state2.mrc')
        call assert_registered('fsc', 'fsc_state2.bin')

    contains

        subroutine assert_registered( imgkind, expected )
            character(len=*), intent(in) :: imgkind, expected
            type(string) :: kind_here, fname
            integer      :: i, nfound
            nfound = 0
            do i = 1,proj%os_out%get_noris()
                kind_here = proj%os_out%get_str(i, 'imgkind')
                if( kind_here%to_char() /= imgkind ) cycle
                nfound = nfound + 1
                fname  = proj%os_out%get_str(i, imgkind)
                call assert_string_eq(expected, fname, imgkind//': the one registered is the selected state''s')
                call assert_int(1, proj%os_out%get_state(i), imgkind//': registered as state 1')
            enddo
            call assert_int(1, nfound, imgkind//': one is registered')
        end subroutine assert_registered

    end subroutine assert_artifacts

    subroutine read_output( root, proj )
        class(string),     intent(in)    :: root
        class(sp_project), intent(inout) :: proj
        type(string) :: output
        output = filepath(filepath(root, OUTPUT_DIR), INPUT_NAME)
        call assert_true(file_exists(output), 'the project is written to '//OUTPUT_DIR//'/')
        if( file_exists(output) ) call proj%read(output)
    end subroutine read_output

    ! states, when given, replaces state
    subroutine run_selection( projfile, oritype, state, prune, nran, states )
        use simple_ui,                      only: make_ui
        use simple_cmdline,                 only: cmdline
        use simple_commanders_project_core, only: commander_selection
        class(string),              intent(in) :: projfile
        character(len=*),           intent(in) :: oritype, prune
        integer,                    intent(in) :: state, nran
        character(len=*), optional, intent(in) :: states
        class(cmdline), allocatable :: cline
        type(commander_selection) :: xselection
        call make_ui
        allocate(cline)
        call cline%set('prg',      'selection')
        call cline%set('projfile', projfile)
        call cline%set('oritype',  oritype)
        if( present(states) )then
            call cline%set('states', states)
        else
            call cline%set('state',  state)
        endif
        call cline%set('nthr',     1)
        if( prune /= '' ) call cline%set('prune', prune)
        if( nran  >  0  ) call cline%set('nran',  nran)
        call xselection%execute(cline)
        call cline%kill
        deallocate(cline)
    end subroutine run_selection

    subroutine make_fixture( projfile, nupdated )
        use simple_string_utils, only: int2str
        class(string), intent(in) :: projfile
        integer,       intent(in) :: nupdated
        class(sp_project), allocatable :: proj
        integer :: i, istk, state
        allocate(proj)
        call proj%os_stk%new(NSTKS, is_ptcl=.false.)
        do istk = 1,NSTKS
            call proj%os_stk%set(istk, 'stk',        'selection_stack'//int2str(istk)//'.mrc')
            call proj%os_stk%set(istk, 'smpd',       SMPD)
            call proj%os_stk%set(istk, 'box',        BOX)
            call proj%os_stk%set(istk, 'nptcls',     NPERSTK)
            call proj%os_stk%set(istk, 'nptcls_stk', NPERSTK)
            call proj%os_stk%set(istk, 'fromp',      (istk - 1) * NPERSTK + 1)
            call proj%os_stk%set(istk, 'top',        istk * NPERSTK)
            call proj%os_stk%set(istk, 'ctf',        'no')
            call proj%os_stk%set_state(istk, 1)
        enddo
        call proj%os_ptcl2D%new(NPTCLS, is_ptcl=.true.)
        do i = 1,NPTCLS
            call proj%os_ptcl2D%set(i, 'stkind', (i - 1) / NPERSTK + 1)
            call proj%os_ptcl2D%set(i, 'indstk', mod(i - 1, NPERSTK) + 1)
            call proj%os_ptcl2D%set_state(i, LABELS(i))
            if( i <= nupdated ) call proj%os_ptcl2D%set(i, 'updatecnt', 1)
        enddo
        proj%os_ptcl3D = proj%os_ptcl2D
        call proj%os_out%new(2 * NSTATES, is_ptcl=.false.)
        do state = 1,NSTATES
            call proj%os_out%set(state, 'imgkind', 'vol')
            call proj%os_out%set(state, 'vol',     'vol_state'//int2str(state)//'.mrc')
            call proj%os_out%set(state, 'state',   state)
            call proj%os_out%set(NSTATES + state, 'imgkind', 'fsc')
            call proj%os_out%set(NSTATES + state, 'fsc',     'fsc_state'//int2str(state)//'.bin')
            call proj%os_out%set(NSTATES + state, 'state',   state)
        enddo
        call proj%update_projinfo(projfile)
        call proj%write(projfile)
        call proj%kill
        deallocate(proj)
    end subroutine make_fixture

end module simple_selection_tester
