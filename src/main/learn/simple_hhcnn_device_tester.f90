!@descr: unit tests of the students' network device: its logits and rotations against the host network's, the tiles' fit, the memory charged, a weights file read back
submodule (simple_hhcnn) simple_hhcnn_device_tester
use, intrinsic :: ieee_arithmetic, only: ieee_is_finite
use simple_test_utils,             only: assert_true, assert_false, assert_int
use simple_rnd,                    only: ran3, gasdev, seed_rnd_fixed
use simple_compute_route,          only: gpu_route_built
use simple_fileio,                 only: del_file
use simple_gpu_budget,             only: gpu_budget, gpu_runtime_reserve
use simple_gpu_device,             only: gpu_session, gpu_device
use simple_gpu_traffic,            only: gpu_traffic, GPU_SENT_WEIGHTS, GPU_SENT_FEATURES, GPU_FETCHED_LOGITS
use simple_hhcnn_device,           only: hhcnn_weight_bytes, hhcnn_forward_bytes, hhcnn_largest_bytes, hhcnn_forward_tile, hhcnn_even_tile,&
    &hhcnn_train_bytes
use simple_hhcnn_device_factory,   only: make_hhcnn_device
implicit none

! the host tester's tiny network, a network whose rings fill the readout's bands (an odd ring dropped by the
! pooling), and the radial tester's
integer,          parameter :: TINY(4)  = [12, 8, 5, 2], BANDED(4) = [16, 70, 7, 3], RADIAL(4) = [12, 16, 4, 2]
integer,          parameter :: VOLUME(4) = [16, 40, 6, 3], LARGE(4) = [64, 48, 200, 8]
integer,          parameter :: LARGE_VOLUME(4) = [64, 40, 60, 8]
integer,          parameter :: NBATCH   = 7, NLARGE = 48
! the device's logits against the host's on a GPU whose matrix products are of reduced precision, relative to the
! batch's largest logit
real(sp),         parameter :: FORWARD_BOUND = 1.1e-2
! The gradient of a batch's loss against the host's backward pass, relative to the host's largest value of the
! weight group, on a GPU whose matrix products are of reduced precision: each sample's loss, the kernels with the
! gate biases and the readout's map, the templates, the scale. The kernels, the gate biases and the map are one
! group, judged against the largest gradient among them all: a product of reduced precision leaves an error of the
! size of the terms summed, not of their sum, so a block whose terms cancel to a small gradient carries the error
! of its neighbours. The device's gradient with the wrong sign has to be outside the bound in every block
real(sp),         parameter :: LOSS_BOUND = 6.e-3, KERNEL_BOUND = 2.e-2, TEMPLATE_BOUND = 1.1e-2, SCALE_BOUND = 9.e-2
! One step of the optimiser from moments of zero moves a weight by the rate against its gradient's sign: a weight
! whose gradient is this share of its own block's largest is one of a clear gradient, and its step has to be the
! host's to this share of the rate
real(sp),         parameter :: CLEAR_SHARE = 5.e-2, STEP_SHARE = 1.e-2
real(sp),         parameter :: TEST_RATE = 1.e-3, TEST_DECAY = 1.e-5
! the charge of one sample's forward pass of the tiny network, counted by hand from its layers
integer(int64),   parameter :: TINY_SAMPLE_BYTES = 57944_int64
character(len=*), parameter :: WEIGHTS_FILE      = 'hhcnn_device_tester_weights.bin'

contains

    module subroutine run_all_hhcnn_device_tests( key )
        character(len=*), intent(in) :: key
        type(gpu_session), target :: session
        type(gpu_budget),  target :: budget
        type(gpu_traffic), target :: traffic
        type(gpu_device) :: gpu
        character(len=:), allocatable :: message
        integer :: status
        write(*,'(A)') '**** running all hhcnn device tests ****'
        call test_tile_fit()
        if( .not. gpu_route_built() )then
            call assert_false(key == 'yes', 'the required network device needs an MLX build')
            write(*,'(A)') '  the device''s checks are skipped, built without MLX'
            return
        endif
        call gpu%new
        if( .not. gpu%is_usable() )then
            call assert_false(key == 'yes', 'the required network device: '//gpu%why_not())
            write(*,'(A)') '  the device''s checks are skipped, '//gpu%why_not()
            call gpu%kill
            return
        endif
        call test_refusal_without_session(gpu)
        call traffic%new
        call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        call session%new(status, message)
        call assert_true(status == 0, 'a GPU session for the network: '//message)
        if( status == 0 )then
            call test_forward('hhcnn, the host tester''s network', TINY,   'hhcnn',  .true.,  .false., session, budget, traffic)
            call test_forward('hhcnn, banded',                    BANDED, 'hhcnn',  .true.,  .false., session, budget, traffic)
            call test_forward('radial',                           RADIAL, 'radial', .true.,  .false., session, budget, traffic)
            call test_forward('volume',                           VOLUME, 'volume', .true.,  .false., session, budget, traffic)
            call test_forward('class student',                    BANDED, 'hhcnn',  .false., .true.,  session, budget, traffic)
            call test_forward('hhcnn, log-sum-exp with mirrors',  TINY,   'hhcnn',  .true.,  .true.,  session, budget, traffic)
            call test_tiles(session, budget, traffic)
            call test_weights_file(session, budget, traffic)
            call test_share_fit(gpu, session)
            call test_training('class student with rotation targets', BANDED, 'hhcnn',  .false., .true.,  .true.,  session, budget, traffic)
            call test_training('class student',                       BANDED, 'hhcnn',  .false., .true.,  .false., session, budget, traffic)
            call test_training('hhcnn',                               BANDED, 'hhcnn',  .true.,  .false., .false., session, budget, traffic)
            call test_training('hhcnn, the host tester''s network',    TINY,   'hhcnn',  .true.,  .false., .false., session, budget, traffic)
            call test_training('radial',                              RADIAL, 'radial', .true.,  .false., .false., session, budget, traffic)
            call test_training('volume',                              VOLUME, 'volume', .true.,  .false., .false., session, budget, traffic)
            call test_memory(gpu, session, LARGE, 'hhcnn', 'hhcnn')
            call test_memory(gpu, session, LARGE_VOLUME, 'volume', 'volume')
            call assert_true(budget%resident_bytes() == 0_int64, 'every network gave its hold back')
        endif
        call session%kill
        call budget%kill
        call gpu%kill
    end subroutine run_all_hhcnn_device_tests

    ! ---- fixtures --------------------------------------------------------------

    ! a batch of random packed tensors (the third plane, where there is one, a transfer function's values) and
    ! positive ring weights
    subroutine random_batch( x, g )
        real(sp), intent(out) :: x(:,:,:,:), g(:,:)
        integer :: i, part, k, p
        do i = 1,size(x,4)
            do part = 1,size(x,3)
                do k = 1,size(x,2)
                    do p = 1,size(x,1)
                        if( part <= 2 )then
                            x(p,k,part,i) = gasdev()
                        else
                            x(p,k,part,i) = 2. * ran3() - 1.
                        endif
                    enddo
                enddo
            enddo
            do k = 1,size(g,1)
                g(k,i) = 0.5 + ran3()
            enddo
        enddo
    end subroutine random_batch

    ! A network of dims (pftsz, nk, classes, width) with templates from random class tensors, as the host tester
    ! makes them, and gate biases of both signs, so that the gate passes and shuts
    subroutine make_net( net, dims, arch, reflect, lse, seed )
        type(hhcnn),      intent(inout) :: net
        integer,          intent(in)    :: dims(4)
        character(len=*), intent(in)    :: arch
        logical,          intent(in)    :: reflect, lse
        integer(int64),   intent(in)    :: seed
        real(sp), allocatable :: xr(:,:,:,:), g(:,:), rotations(:,:,:,:)
        real(sp) :: az, tilt
        integer  :: b, c
        call net%new(dims(1), dims(2), dims(3), dims(4), seed, reflect, lse, arch)
        allocate(xr(dims(1),dims(2),net%planes,dims(3)), g(dims(2),dims(3)))
        call random_batch(xr, g)
        g = 1.
        if( net%planes == 3 )then
            ! one frame a class, no two alike
            allocate(rotations(3,3,1,dims(3)))
            do c = 1,dims(3)
                az   = 0.33 + 0.7 * real(c)
                tilt = 0.29 * real(c)
                rotations(1,:,1,c) = [cos(az), sin(az), 0.]
                rotations(2,:,1,c) = [-sin(az)*cos(tilt), cos(az)*cos(tilt), sin(tilt)]
                rotations(3,:,1,c) = [sin(az)*sin(tilt), -cos(az)*sin(tilt), cos(tilt)]
            enddo
            call net%setup_sections(1, rotations)
        endif
        call net%prepare_work(1)
        call net%init_templates(xr, g(:,1))
        do b = 1,CNN_NBLK
            do c = 1,net%conv(b)%cout
                net%conv(b)%b(c) = merge(0.05, -0.4, mod(c,2) == 1)
            enddo
        enddo
    end subroutine make_net

    ! the weights a forward pass reads: the kernels, the biases, the readout's map and scale, the templates of the
    ! ring bands in use
    integer(int64) function weights_in_use( net ) result( n )
        type(hhcnn), intent(in) :: net
        integer :: b
        n = size(net%rd%wread,kind=int64) + 1_int64 + 2_int64 * CNN_NREAD * net%rd%kread * (CNN_MREAD + 1) * net%nclasses
        do b = 1,CNN_NBLK
            n = n + size(net%conv(b)%w,kind=int64) + size(net%conv(b)%b,kind=int64)
        enddo
    end function weights_in_use

    ! the host's forward pass of every sample: logits, posteriors, every score, the best rotations and whether the
    ! reflection scored them; nshut the gated values the gate shut
    subroutine host_forward( net, x, g, logits, prob, scores, rbest, refl, nshut )
        type(hhcnn),           intent(inout) :: net
        real(sp),              intent(in)    :: x(:,:,:,:), g(:,:)
        real(sp), allocatable, intent(out)   :: logits(:,:), prob(:,:), scores(:,:,:)
        integer,  allocatable, intent(out)   :: rbest(:,:)
        logical,  allocatable, intent(out)   :: refl(:,:)
        integer,               intent(out)   :: nshut
        integer :: i, b, n
        n = size(x,4)
        allocate(logits(net%nclasses,n), prob(net%nclasses,n), scores(net%nrots,2*net%nclasses,n), rbest(net%nclasses,n), &
            &refl(net%nclasses,n))
        nshut = 0
        call net%prepare_work(1)
        do i = 1,n
            call net%forward_sample(net%work(1), x(:,:,:,i), g(:,i), 0.)
            logits(:,i)   = net%work(1)%logits
            prob(:,i)     = net%work(1)%prob
            scores(:,:,i) = net%work(1)%scores
            rbest(:,i)    = net%work(1)%rbest
            refl(:,i)     = net%work(1)%refl
            do b = 1,CNN_NBLK
                nshut = nshut + count(net%work(1)%blk(b)%gated == 0. .and. net%work(1)%blk(b)%pre /= 0.)
            enddo
        enddo
    end subroutine host_forward

    ! the network's device made on the session and adopted
    subroutine to_device( net, session, budget, traffic, label )
        type(hhcnn),               intent(inout) :: net
        type(gpu_session), target, intent(inout) :: session
        type(gpu_budget),  target, intent(inout) :: budget
        type(gpu_traffic), target, intent(inout) :: traffic
        character(len=*),          intent(in)    :: label
        class(hhcnn_device), allocatable :: device
        character(len=:),    allocatable :: message
        integer :: status
        call make_hhcnn_device(session, budget, traffic, device, status, message)
        call assert_true(status == 0, label//': the device is made: '//message)
        if( status /= 0 ) return
        call net%adopt_device(device, status, message)
        call assert_true(status == 0 .and. net%on_device(), label//': the network is on its device: '//message)
    end subroutine to_device

    ! ---- the size functions ------------------------------------------------------

    ! a tile is the most samples whose charge fits the room and whose largest array fits the largest buffer
    subroutine test_tile_fit()
        type(hhcnn)           :: net
        type(hhcnn_net_shape) :: shape
        integer(int64)        :: one, big
        write(*,'(A)') 'test_tile_fit'
        call net%new(TINY(1), TINY(2), TINY(3), TINY(4), 20261226_int64, .true., .false.)
        call net%device_shape(shape)
        one = hhcnn_forward_bytes(shape, 1)
        big = hhcnn_largest_bytes(shape, 1)
        call assert_true(one == TINY_SAMPLE_BYTES, 'a sample of the tiny network is charged its layers'' arrays')
        call assert_true(hhcnn_forward_bytes(shape, 37) == 37_int64 * one, 'a tile''s charge is its samples''')
        call assert_int(37, hhcnn_forward_tile(shape, 100, 37_int64 * one, -1_int64), 'the room of 37 samples exactly: a tile of 37')
        call assert_int(36, hhcnn_forward_tile(shape, 100, 37_int64 * one - 1_int64, -1_int64), 'one byte short: a tile of 36')
        call assert_int(1,  hhcnn_forward_tile(shape, 100, one, -1_int64), 'the room of one sample: a tile of one')
        call assert_int(0,  hhcnn_forward_tile(shape, 100, one - 1_int64, -1_int64), 'one byte short of a sample: no tile')
        call assert_int(5,  hhcnn_forward_tile(shape, 100, -1_int64, 5_int64 * big), 'the largest buffer of 5 samples exactly: a tile of 5')
        call assert_int(4,  hhcnn_forward_tile(shape, 100, -1_int64, 5_int64 * big - 1_int64), 'one byte short: a tile of 4')
        call assert_int(100, hhcnn_forward_tile(shape, 100, -1_int64, -1_int64), 'no limit: the batch whole')
        call assert_int(20, hhcnn_forward_tile(shape, 20, 37_int64 * one, 30_int64 * big), 'a batch below both limits: whole')
        call assert_true(hhcnn_weight_bytes(shape) >= 4_int64 * net%get_nweights(), 'the resident charge holds every weight')
        call assert_int(34, hhcnn_even_tile(100, 37), 'a batch of 100 in tiles of at most 37: three tiles of 34')
        call assert_int(37, hhcnn_even_tile(37, 37),  'a batch that fits is one tile')
        call assert_int(1,  hhcnn_even_tile(5, 1),    'tiles of one')
        call assert_int(0,  hhcnn_even_tile(5, 0),    'no tile without room')
        call net%kill
    end subroutine test_tile_fit

    ! ---- the device --------------------------------------------------------------

    subroutine test_refusal_without_session( gpu )
        type(gpu_device), intent(in) :: gpu
        type(gpu_session),   target      :: session
        type(gpu_budget),    target      :: budget
        type(gpu_traffic),   target      :: traffic
        class(hhcnn_device), allocatable :: device
        character(len=:),    allocatable :: message
        integer :: status
        write(*,'(A)') 'test_refusal_without_session'
        call traffic%new
        call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        call make_hhcnn_device(session, budget, traffic, device, status, message)
        call assert_true(status /= 0 .and. .not. allocated(device), 'no device without a GPU session')
        call budget%kill
    end subroutine test_refusal_without_session

    ! The device's logits against the host's on one batch, every class's rotation against the host's scores, the
    ! posterior, and what crossed; the fixture exercises what a fault in a layer would change
    subroutine test_forward( label, dims, arch, reflect, lse, session, budget, traffic )
        character(len=*),          intent(in)    :: label, arch
        integer,                   intent(in)    :: dims(4)
        logical,                   intent(in)    :: reflect, lse
        type(gpu_session), target, intent(inout) :: session
        type(gpu_budget),  target, intent(inout) :: budget
        type(gpu_traffic), target, intent(inout) :: traffic
        type(hhcnn) :: net, other_net
        real(sp), allocatable :: x(:,:,:,:), g(:,:), lh(:,:), ph(:,:), sh(:,:,:)
        integer,  allocatable :: rb(:,:)
        logical,  allocatable :: rf(:,:)
        type(gpu_traffic) :: before, crossed
        real(sp)          :: top, stop, err, other, rerr
        integer           :: i, ic, jc, r, nshut, nsame, nbad
        write(*,'(A)') 'test_forward: '//label
        call seed_rnd_fixed(20261226)
        call make_net(net, dims, arch, reflect, lse, 20261227_int64)
        allocate(x(dims(1),dims(2),net%planes,NBATCH), g(dims(2),NBATCH))
        call random_batch(x, g)
        call host_forward(net, x, g, lh, ph, sh, rb, rf, nshut)
        call assert_true(nshut > 0, label//': the fixture''s gate shuts somewhere')
        if( reflect ) call assert_true(any(rf) .and. .not. all(rf), label//': the fixture has classes the reflection scores and classes the map scores')
        before = traffic
        call to_device(net, session, budget, traffic, label)
        if( .not. net%on_device() ) return
        call net%predict_batch(NBATCH, x, g)
        crossed = traffic%since(before)
        top   = maxval(abs(lh))
        stop  = maxval(abs(sh(:,1:merge(2,1,reflect)*dims(3),:)))
        err   = maxval(abs(net%blogits(:,1:NBATCH) - lh)) / top
        other = 0.
        rerr  = 0.
        nsame = 0
        nbad  = 0
        do i = 1,NBATCH
            other = other + maxval(abs(net%blogits(:,i) - lh(:,mod(i,NBATCH)+1))) / top / real(NBATCH)
            do ic = 1,dims(3)
                r  = abs(net%brot(ic,i))
                jc = ic + merge(dims(3), 0, net%brot(ic,i) < 0)
                if( r < 1 .or. r > net%nrots .or. (net%brot(ic,i) < 0 .and. .not. reflect) )then
                    nbad = nbad + 1
                    cycle
                endif
                ! the host's score at the device's rotation against the host's best: equal scores may differ in place
                rerr = max(rerr, (sh(rb(ic,i), ic + merge(dims(3), 0, rf(ic,i)), i) - sh(r,jc,i)) / stop)
                if( r == rb(ic,i) .and. ((net%brot(ic,i) < 0) .eqv. rf(ic,i)) ) nsame = nsame + 1
            enddo
        enddo
        write(*,'(A,ES10.2,A,ES10.2,A,ES10.2)') '  logits against the host''s, relative to the largest: ', err, &
            &'; another sample''s: ', other, '; rotations'' scores: ', rerr
        write(*,'(A,I0,A,I0,A,I0)') '  rotations equal to the host''s: ', nsame, ' of ', NBATCH * dims(3), '; values the gate shut: ', nshut
        call assert_true(all(ieee_is_finite(net%blogits(:,1:NBATCH))), label//': the device''s logits are finite')
        call assert_true(err <= FORWARD_BOUND, label//': the device''s logits are the host''s within the forward bound')
        call assert_true(other > FORWARD_BOUND .and. other > 10. * err, label//': and not another sample''s (negative control)')
        call assert_int(0, nbad, label//': every rotation is one of the grid''s, a reflection only where the network has them')
        call assert_true(rerr <= FORWARD_BOUND, label//': each class''s rotation scores the host''s best within the forward bound')
        call assert_true(crossed%bytes_sent(GPU_SENT_WEIGHTS) >= 4_int64 * weights_in_use(net), label//': the weights sent are counted')
        call assert_true(crossed%bytes_sent(GPU_SENT_FEATURES) >= 4_int64 * size(x,kind=int64), label//': the batch sent is counted')
        call assert_true(crossed%bytes_fetched(GPU_FETCHED_LOGITS) == 8_int64 * dims(3) * NBATCH, label//': the logits and rotations fetched are counted')
        call assert_true(crossed%calls() > 0_int64, label//': the calls are counted')
        ! a change of the weights leaves no device behind
        call make_net(other_net, dims, arch, reflect, lse, 20261228_int64)
        call net%copy_weights_from(other_net)
        call assert_false(net%on_device(), label//': new weights drop the device')
        call other_net%kill
        call net%kill
    end subroutine test_forward

    ! A batch in tiles is the host's batch, each sample in its place; the tile is the room's exact fit, one sample
    ! less one byte short, and a room below one sample is refused
    subroutine test_tiles( session, budget, traffic )
        type(gpu_session), target, intent(inout) :: session
        type(gpu_budget),  target, intent(inout) :: budget
        type(gpu_traffic), target, intent(inout) :: traffic
        type(hhcnn)           :: net
        type(hhcnn_net_shape) :: shape
        real(sp),         allocatable :: x(:,:,:,:), g(:,:), whole(:,:), lg(:,:), lh(:,:), ph(:,:), sh(:,:,:)
        integer,          allocatable :: rt(:,:), rb(:,:)
        logical,          allocatable :: rf(:,:)
        character(len=:), allocatable :: message
        integer(int64) :: one, room
        integer        :: status, nshut, k
        real(sp)       :: err, top
        write(*,'(A)') 'test_tiles'
        call seed_rnd_fixed(20261228)
        call make_net(net, BANDED, 'hhcnn', .true., .false., 20261229_int64)
        allocate(x(BANDED(1),BANDED(2),2,NBATCH), g(BANDED(2),NBATCH), lg(BANDED(3),NBATCH), rt(BANDED(3),NBATCH))
        call random_batch(x, g)
        call host_forward(net, x, g, lh, ph, sh, rb, rf, nshut)
        top = maxval(abs(lh))
        call to_device(net, session, budget, traffic, 'tiles')
        if( .not. net%on_device() ) return
        call net%device_shape(shape)
        one  = hhcnn_forward_bytes(shape, 1)
        room = net%card%room
        call net%predict_batch(NBATCH, x, g)
        call assert_int(NBATCH, net%card%tile, 'the budget''s room takes the batch whole')
        whole = net%blogits(:,1:NBATCH)
        do k = 3,2,-1
            ! the room of three samples exactly, then one byte short of it
            net%card%room = 3_int64 * one - int(3 - k,int64)
            call net%predict_batch(NBATCH, x, g)
            call assert_int(k, net%card%tile, 'the room of three samples, less '//merge('no  ', 'one ', k == 3)//'byte: its tile')
            err = maxval(abs(net%blogits(:,1:NBATCH) - lh)) / top
            write(*,'(A,I0,A,ES10.2,A,ES10.2)') '  tiles of ', k, ': logits against the host''s ', err, ', against the whole batch''s ', &
                &maxval(abs(net%blogits(:,1:NBATCH) - whole)) / top
            call assert_true(err <= FORWARD_BOUND, 'a batch in tiles is the host''s within the forward bound, each sample in its place')
        enddo
        call assert_true(net%card%peak_bound == hhcnn_forward_bytes(shape, NBATCH), 'the charge recorded is the largest tile''s')
        ! a last tile that the batch does not fill: 7 samples in tiles of 4, the last one filled up and read in part
        net%card%room = 5_int64 * one
        call net%predict_batch(NBATCH, x, g)
        call assert_int(4, net%card%tile, 'the room of five samples: seven samples in two tiles of four')
        err = maxval(abs(net%blogits(:,1:NBATCH) - lh)) / top
        call assert_true(err <= FORWARD_BOUND, 'a batch whose last tile is filled up is the host''s within the forward bound')
        net%card%room = one - 1_int64
        call net%card%forward(NBATCH, x, g, lg, rt, status, message)
        call assert_true(status /= 0, 'one byte short of a sample: the batch is refused: '//message)
        net%card%room = room
        call net%kill
    end subroutine test_tiles

    ! a weights file the host wrote, read by another network that predicts on the device: the writer's logits
    subroutine test_weights_file( session, budget, traffic )
        type(gpu_session), target, intent(inout) :: session
        type(gpu_budget),  target, intent(inout) :: budget
        type(gpu_traffic), target, intent(inout) :: traffic
        type(hhcnn)  :: writer, reader
        type(string) :: fname
        real(sp), allocatable :: x(:,:,:,:), g(:,:), lh(:,:), ph(:,:), sh(:,:,:)
        integer,  allocatable :: rb(:,:)
        logical,  allocatable :: rf(:,:)
        real(sp) :: err
        integer  :: nshut, k
        write(*,'(A)') 'test_weights_file'
        do k = 1,2
            call seed_rnd_fixed(20261230 + k)
            ! the pose student's network, then the class student's
            call make_net(writer, BANDED, 'hhcnn', k == 1, k == 2, 20261231_int64)
            allocate(x(BANDED(1),BANDED(2),2,NBATCH), g(BANDED(2),NBATCH))
            call random_batch(x, g)
            call host_forward(writer, x, g, lh, ph, sh, rb, rf, nshut)
            fname = WEIGHTS_FILE
            call writer%write_weights(fname)
            call reader%new(BANDED(1), BANDED(2), BANDED(3), BANDED(4), 7_int64, k == 1, k == 2)
            call reader%read_weights(fname)
            call del_file(fname)
            call assert_true(reader%weights_identical(writer), 'the file read back is the writer''s weights')
            call to_device(reader, session, budget, traffic, 'weights file')
            if( reader%on_device() )then
                call reader%predict_batch(NBATCH, x, g)
                err = maxval(abs(reader%blogits(:,1:NBATCH) - lh)) / maxval(abs(lh))
                write(*,'(A,ES10.2)') '  a host-written file predicting on the device, logits against the writer''s host pass: ', err
                call assert_true(err <= FORWARD_BOUND, 'a file the host wrote predicts on the device within the forward bound')
            endif
            call writer%kill
            call reader%kill
            deallocate(x, g, lh, ph, sh, rb, rf)
        enddo
    end subroutine test_weights_file

    ! A share that holds the network and one sample's forward pass exactly takes the network with tiles of one; one
    ! byte short the device refuses the network, and the host keeps predicting
    subroutine test_share_fit( gpu, session )
        type(gpu_device),          intent(in)    :: gpu
        type(gpu_session), target, intent(inout) :: session
        type(gpu_budget),  target :: budget
        type(gpu_traffic), target :: traffic
        type(hhcnn)           :: net
        type(hhcnn_net_shape) :: shape
        class(hhcnn_device), allocatable :: device
        character(len=:),    allocatable :: message
        real(sp),            allocatable :: x(:,:,:,:), g(:,:)
        integer(int64) :: need
        integer        :: status, short
        write(*,'(A)') 'test_share_fit'
        call seed_rnd_fixed(20270103)
        call make_net(net, BANDED, 'hhcnn', .true., .false., 20270104_int64)
        allocate(x(BANDED(1),BANDED(2),2,NBATCH), g(BANDED(2),NBATCH))
        call random_batch(x, g)
        call net%device_shape(shape)
        need = hhcnn_weight_bytes(shape) + hhcnn_forward_bytes(shape, 1)
        if( gpu%memory_bytes() <= 0_int64 )then
            write(*,'(A)') '  skipped: the device does not report its memory, so no share bounds a network'
            call net%kill
            return
        endif
        call traffic%new
        do short = 0,1
            call budget%new(gpu%memory_bytes(), gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory(), need - int(short,int64))
            call assert_true(budget%share_bytes() == need - int(short,int64), 'the share is the one asked for')
            call make_hhcnn_device(session, budget, traffic, device, status, message)
            call assert_true(status == 0, 'a device on the small share: '//message)
            call net%adopt_device(device, status, message)
            if( short == 0 )then
                call assert_true(status == 0 .and. net%on_device(), 'the share of the network and one sample exactly: adopted: '//message)
                if( net%on_device() )then
                    call net%predict_batch(NBATCH, x, g)
                    call assert_int(1, net%card%tile, 'and its tiles are of one sample')
                endif
            else
                call assert_true(status /= 0 .and. .not. net%on_device() .and. .not. allocated(device), 'one byte short: refused, the host predicts: '//message)
            endif
            call net%drop_device
            call assert_true(budget%resident_bytes() == 0_int64, 'the share''s hold is given back')
            call budget%kill
        enddo
        call net%kill
    end subroutine test_share_fit

    ! The gradient of one batch's loss on the device against the host's backward pass, every weight group, and one
    ! step of the optimiser from the same weights against the host's. With a maximum readout the gradient follows
    ! each class's best rotation: the groups are judged when the device's rotations are the host's, as they are on
    ! these networks, and reported otherwise. The feature volume's gradient is reported; its step is judged
    subroutine test_training( label, dims, arch, reflect, lse, rot, session, budget, traffic )
        character(len=*),          intent(in)    :: label, arch
        integer,                   intent(in)    :: dims(4)
        logical,                   intent(in)    :: reflect, lse, rot
        type(gpu_session), target, intent(inout) :: session
        type(gpu_budget),  target, intent(inout) :: budget
        type(gpu_traffic), target, intent(inout) :: traffic
        type(hhcnn)             :: net, host
        type(cnn_grad)          :: gr
        type(hhcnn_net_weights) :: gd, gd3, w0
        type(hhcnn_net_shape)   :: shape
        integer(int64)          :: room
        integer                 :: nvox, nper
        real(sp),         allocatable :: x(:,:,:,:), g(:,:), side(:), t(:,:), tq(:,:,:), losses(:), logits(:,:), vg(:,:,:)
        real(sp),         allocatable :: lh(:,:), ph(:,:), sh(:,:,:), gt(:,:)
        integer,          allocatable :: tqc(:,:), rb(:,:)
        logical,          allocatable :: rf(:,:)
        real(dp),         allocatable :: losses_h(:)
        character(len=:), allocatable :: message
        real(sp) :: loss_h, fm_h, loss_d, fm_d, e_loss, e_kern, e_sign, g_kern, e_tmpl, e_scale, e_vol, e
        integer  :: status, i, b, nch, nshut, nsame, nclear, nbad, ncl, nbd, cin, ci, ik, rlo, rhi
        logical  :: l_same
        write(*,'(A)') 'test_training: '//label
        ! two networks of the same weights: the host's steps on one, the device's on the other
        call seed_rnd_fixed(20270105)
        call make_net(net, dims, arch, reflect, lse, 20270106_int64)
        call seed_rnd_fixed(20270105)
        call make_net(host, dims, arch, reflect, lse, 20270106_int64)
        call assert_true(host%weights_identical(net), label//': two networks of one recipe hold the same weights')
        allocate(x(dims(1),dims(2),net%planes,NBATCH), g(dims(2),NBATCH), side(NBATCH), t(dims(3),NBATCH), source=0.)
        allocate(losses(NBATCH), logits(dims(3),NBATCH), losses_h(NBATCH))
        call random_batch(x, g)
        do i = 1,NBATCH
            do b = 1,dims(3)
                t(b,i) = 0.1 + ran3()
            enddo
            t(:,i) = t(:,i) / sum(t(:,i))
        enddo
        if( rot )then
            ! two target classes a row, the second without a class on every third row
            allocate(tq(net%get_nrot_targets(),2,NBATCH), source=0.)
            allocate(tqc(2,NBATCH), source=0)
            do i = 1,NBATCH
                tqc(:,i) = [1 + mod(i, dims(3)), 1 + mod(i + 2, dims(3))]
                if( mod(i,3) == 0 ) tqc(2,i) = 0
                do b = 1,size(tq,1),3
                    tq(b,1,i) = 0.05 * ran3()
                enddo
                tq(5,2,i) = 0.2
                tq(size(tq,1),2,i) = 0.1
            enddo
        endif
        ! the host's backward pass over the batch
        call net%alloc_grad(gr)
        call net%zero_grad(gr)
        call net%ensure_chunks(NBATCH, nch)
        do i = 1,NBATCH
            call net%forward_sample(net%work(1), x(:,:,:,i), g(:,i), 0.)
            if( rot )then
                call net%backward_sample(net%work(1), t(:,i), gr, losses_h(i), i, tq(:,:,i), tqc(:,i))
            else
                call net%backward_sample(net%work(1), t(:,i), gr, losses_h(i), i)
            endif
        enddo
        call net%template_grads(NBATCH)
        if( arch == 'volume' )then
            allocate(vg, mold=net%voxels)
            call net%volume_gradient(vg)
        endif
        call host_forward(net, x, g, lh, ph, sh, rb, rf, nshut)
        ! the device's
        call to_device(net, session, budget, traffic, label)
        if( .not. net%on_device() ) return
        call assert_true(net%training_fits(NBATCH), label//': a step on the batch fits the budget')
        call net%predict_batch(NBATCH, x, g)
        nsame = count(abs(net%brot(:,1:NBATCH)) == rb .and. ((net%brot(:,1:NBATCH) < 0) .eqv. rf))
        l_same = lse .or. nsame == size(rb)
        if( rot )then
            call net%card%gradient(NBATCH, x, g, t, gd, losses, logits, status, message, tq, tqc)
        else
            call net%card%gradient(NBATCH, x, g, t, gd, losses, logits, status, message)
        endif
        call assert_true(status == 0, label//': the device differentiates the batch: '//message)
        if( status /= 0 ) return
        e_loss  = real(maxval(abs(real(losses,dp) - losses_h)) / maxval(abs(losses_h)))
        ! the kernels, the gate biases and the map against the largest gradient among them; e_sign is the same
        ! difference of the device's gradient with the wrong sign, in the block that shows it least
        g_kern  = maxval(abs(gr%dwread))
        e_kern  = maxval(abs(gd%wread - gr%dwread))
        e_sign  = maxval(abs(gd%wread + gr%dwread))
        do b = 1,CNN_NBLK
            g_kern = max(g_kern, maxval(abs(gr%blk(b)%dw)), maxval(abs(gr%blk(b)%db)))
            e_kern = max(e_kern, maxval(abs(gd%blk(b)%w - gr%blk(b)%dw)), maxval(abs(gd%blk(b)%b - gr%blk(b)%db)))
            e_sign = min(e_sign, maxval(abs(gd%blk(b)%w + gr%blk(b)%dw)), maxval(abs(gd%blk(b)%b + gr%blk(b)%db)))
        enddo
        e_kern  = e_kern / g_kern
        e_sign  = e_sign / g_kern
        e_scale = abs(gd%scale - gr%dscale) / abs(gr%dscale)
        e_tmpl  = 0.
        e_vol   = 0.
        if( arch == 'volume' )then
            e_vol = maxval(abs(gd%voxels - vg)) / maxval(abs(vg))
        else
            e_tmpl = maxval(abs(gd%tmpl - net%gtmpl)) / maxval(abs(net%gtmpl))
        endif
        write(*,'(A,ES9.2,A,ES9.2,A,ES9.2,A,ES9.2,A,ES9.2,A,ES9.2,A,I0,A,I0)') '  against the host''s backward pass: losses ', e_loss, &
            &', kernels, biases and map ', e_kern, ' (with the wrong sign ', e_sign, '), templates ', e_tmpl, ', volume ', e_vol, &
            &', scale ', e_scale, '; rotations the host''s ', nsame, ' of ', size(rb)
        call assert_true(all(ieee_is_finite(losses)) .and. ieee_is_finite(e_kern) .and. ieee_is_finite(e_tmpl) .and. ieee_is_finite(e_vol) &
            &.and. ieee_is_finite(e_scale), label//': the device''s losses and gradients are finite')
        call assert_true(e_loss <= LOSS_BOUND, label//': each sample''s loss is the host''s within its bound')
        if( l_same )then
            call assert_true(e_kern <= KERNEL_BOUND, label//': the kernels'', gate biases'' and readout map''s gradients are the host''s')
            call assert_true(e_sign > KERNEL_BOUND, label//': a gradient of the wrong sign is outside the bound in every block')
            if( arch /= 'volume' ) call assert_true(e_tmpl <= TEMPLATE_BOUND, label//': the templates'' gradient is the host''s')
            call assert_true(e_scale <= SCALE_BOUND, label//': the scale''s gradient is the host''s')
        else
            write(*,'(A)') '  the device''s best rotations differ from the host''s: the gradients are reported, not judged'
        endif
        ! the same gradient in tiles of three samples, the last filled up: the charge of three exactly as the room
        room = net%card%room
        nvox = 0
        nper = 0
        if( arch == 'volume' )then
            nvox = size(net%voxels,2)
            nper = net%sections%ntaps()
        endif
        call net%device_shape(shape)
        net%card%room = hhcnn_train_bytes(shape, 3, nvox, nper)
        if( rot )then
            call net%card%gradient(NBATCH, x, g, t, gd3, losses, logits, status, message, tq, tqc)
        else
            call net%card%gradient(NBATCH, x, g, t, gd3, losses, logits, status, message)
        endif
        call assert_true(status == 0, label//': the device differentiates the batch in tiles: '//message)
        call assert_int(3, net%card%tile, label//': the room of a step on three samples exactly: tiles of three')
        e = real(maxval(abs(real(losses,dp) - losses_h)) / maxval(abs(losses_h)))
        do b = 1,CNN_NBLK
            e = max(e, maxval(abs(gd3%blk(b)%w - gd%blk(b)%w)) / maxval(abs(gd%blk(b)%w)))
        enddo
        if( arch == 'volume' )then
            e = max(e, maxval(abs(gd3%voxels - gd%voxels)) / maxval(abs(gd%voxels)))
        else
            e = max(e, maxval(abs(gd3%tmpl - gd%tmpl)) / maxval(abs(gd%tmpl)))
        endif
        write(*,'(A,ES9.2)') '  in tiles of three: losses against the host''s, kernels and templates against the whole batch''s ', e
        call assert_true(e <= LOSS_BOUND, label//': the gradient summed over tiles is the whole batch''s')
        net%card%room = hhcnn_train_bytes(shape, 3, nvox, nper) - 1_int64
        if( rot )then
            call net%card%gradient(NBATCH, x, g, t, gd3, losses, logits, status, message, tq, tqc)
        else
            call net%card%gradient(NBATCH, x, g, t, gd3, losses, logits, status, message)
        endif
        call assert_true(status == 0 .and. net%card%tile == 2, label//': one byte short: tiles of two')
        net%card%room = room
        ! one step of each from the same weights
        call net%card%fetch(w0, status, message)
        call assert_true(status == 0, label//': the device returns its weights: '//message)
        if( rot )then
            call host%train_batch(NBATCH, x, g, side, t, TEST_RATE, TEST_DECAY, loss_h, fm_h, tq, tqc)
            call net%train_batch(NBATCH, x, g, side, t, TEST_RATE, TEST_DECAY, loss_d, fm_d, tq, tqc)
        else
            call host%train_batch(NBATCH, x, g, side, t, TEST_RATE, TEST_DECAY, loss_h, fm_h)
            call net%train_batch(NBATCH, x, g, side, t, TEST_RATE, TEST_DECAY, loss_d, fm_d)
        endif
        call assert_true(net%on_device() .and. net%l_card_newer, label//': the step ran on the device')
        call assert_true(abs(loss_d - loss_h) <= LOSS_BOUND * abs(loss_h), label//': the step''s mean loss is the host''s')
        call assert_true(abs(fm_d - fm_h) <= 1. / real(NBATCH) + epsilon(1.), label//': the step''s mode agreement is the host''s to one sample')
        call net%pull_weights
        call assert_false(net%l_card_newer, label//': the weights are back on the host')
        nclear = 0
        nbad   = 0
        do b = 1,CNN_NBLK
            ! the kernels' gradients as the optimiser takes them: a symmetric kernel's two angle offsets summed
            gt = gr%blk(b)%dw
            if( net%planes == 2 )then
                cin = net%conv(b)%cin
                do ik = -1,1
                    do ci = 1,cin
                        rlo = ci + 3*cin*(ik+1)
                        rhi = rlo + 2*cin
                        gt(:,rlo) = gt(:,rlo) + gt(:,rhi)
                        gt(:,rhi) = gt(:,rlo)
                    enddo
                enddo
            endif
            call count_steps(reshape(gt, [size(gt)]), reshape(w0%blk(b)%w, [size(gt)]), reshape(host%conv(b)%w, [size(gt)]), &
                &reshape(net%conv(b)%w, [size(gt)]), ncl, nbd)
            nclear = nclear + ncl
            nbad   = nbad + nbd
            call count_steps(gr%blk(b)%db, w0%blk(b)%b, host%conv(b)%b, net%conv(b)%b, ncl, nbd)
            nclear = nclear + ncl
            nbad   = nbad + nbd
        enddo
        call count_steps(reshape(gr%dwread, [size(gr%dwread)]), reshape(w0%wread, [size(gr%dwread)]), &
            &reshape(host%rd%wread, [size(gr%dwread)]), reshape(net%rd%wread, [size(gr%dwread)]), ncl, nbd)
        nclear = nclear + ncl
        nbad   = nbad + nbd
        call count_steps([gr%dscale], [w0%scale], [host%rd%scale], [net%rd%scale], ncl, nbd)
        nclear = nclear + ncl
        nbad   = nbad + nbd
        if( arch == 'volume' )then
            call count_steps(reshape(vg, [size(vg)]), reshape(w0%voxels, [size(vg)]), reshape(host%voxels, [size(vg)]), &
                &reshape(net%voxels, [size(vg)]), ncl, nbd)
            e = maxval(abs(net%rd%tmpl - host%rd%tmpl)) / maxval(abs(host%rd%tmpl))
            write(*,'(A,I0,A,I0,A,ES9.2)') '  the volume''s step: voxels of a clear gradient ', ncl, ', stepped unlike the host''s ', nbd, &
                &'; the templates projected from it against the host''s ', e
            call assert_true(ncl > 0 .and. e <= FORWARD_BOUND, label//': the volume stepped on the device projects the host''s templates')
        else
            call count_steps(net%gtmpl, w0%tmpl, host%rd%tmpl, net%rd%tmpl, ncl, nbd)
        endif
        nclear = nclear + ncl
        nbad   = nbad + nbd
        write(*,'(A,I0,A,I0)') '  one step: weights of a clear gradient ', nclear, ', stepped unlike the host''s ', nbad
        call assert_true(nclear > 0, label//': the batch gives clear gradients')
        if( l_same ) call assert_int(0, nbad, label//': every weight of a clear gradient steps as the host''s')
        call assert_true(budget%resident_bytes() > 0_int64, label//': the weights and their moments are on the budget')
        call net%kill
        call host%kill
        call assert_true(budget%resident_bytes() == 0_int64, label//': the trained network gave its hold back')
    end subroutine test_training

    ! Of one weight group, with the host's gradient grad, the weights before the step w0, after the host's step wh
    ! and after the device's wd: those whose gradient is a clear share of the group's largest, and of them those
    ! the device moved unlike the host
    subroutine count_steps( grad, w0, wh, wd, nclear, nbad )
        real(sp), intent(in)  :: grad(:), w0(:), wh(:), wd(:)
        integer,  intent(out) :: nclear, nbad
        real(sp) :: top
        integer  :: i
        nclear = 0
        nbad   = 0
        top    = maxval(abs(grad))
        if( .not. (top > 0.) ) return
        do i = 1,size(grad)
            if( abs(grad(i)) < CLEAR_SHARE * top ) cycle
            nclear = nclear + 1
            if( abs((wd(i) - w0(i)) - (wh(i) - w0(i))) > STEP_SHARE * TEST_RATE ) nbad = nbad + 1
        enddo
    end subroutine count_steps

    ! The library's peak over a network's load and its largest tile is within what the device charged: its resident
    ! bytes and the tile's; then over a training step on the same batch, within the weights, their moments and the
    ! step's charge
    subroutine test_memory( gpu, session, dims, arch, label )
        type(gpu_device),          intent(in)    :: gpu
        type(gpu_session), target, intent(inout) :: session
        integer,                   intent(in)    :: dims(4)
        character(len=*),          intent(in)    :: arch, label
        type(gpu_budget),  target :: budget
        type(gpu_traffic), target :: traffic
        type(hhcnn)           :: net
        type(hhcnn_net_shape) :: shape
        real(sp), allocatable :: x(:,:,:,:), g(:,:), side(:), t(:,:)
        real(sp)       :: loss, fm
        integer(int64) :: charge, resident, device_bytes
        integer        :: i, nvox, ntaps
        write(*,'(A)') 'test_memory: '//label
        call seed_rnd_fixed(20270101)
        call traffic%new
        call make_net(net, dims, arch, .true., .false., 20270102_int64)
        call net%device_shape(shape)
        nvox  = 0
        ntaps = 0
        if( arch == 'volume' )then
            nvox  = size(net%voxels,2)
            ntaps = net%sections%ntaps()
        endif
        ! the node's device, or where that is smaller one whose work share is a step on the whole batch: the step is
        ! then one tile on every machine
        device_bytes = gpu%memory_bytes()
        if( device_bytes > 0_int64 ) device_bytes = max(device_bytes, 2_int64 * (hhcnn_weight_bytes(shape) +&
            &hhcnn_train_bytes(shape, NLARGE, nvox, ntaps)) + gpu_runtime_reserve(gpu%shares_host_memory()))
        call budget%new(device_bytes, gpu%largest_buffer_bytes(), 1, gpu%shares_host_memory())
        allocate(x(dims(1),dims(2),net%planes,NLARGE), g(dims(2),NLARGE), side(NLARGE), t(dims(3),NLARGE), source=0.)
        call random_batch(x, g)
        do i = 1,NLARGE
            t(1 + mod(i, dims(3)),i) = 1.
        enddo
        call to_device(net, session, budget, traffic, 'memory')
        if( net%on_device() )then
            resident = budget%resident_bytes()
            call assert_true(resident >= hhcnn_weight_bytes(shape), label//': the network''s resident bytes are on the budget')
            call net%predict_batch(NLARGE, x, g)
            call assert_int(NLARGE, net%card%tile, label//': the batch is one tile')
            charge = resident + net%card%peak_bound
            write(*,'(A,I0,A,I0,A,F6.3)') '  forward: the library''s peak ', traffic%peak_bytes(), ' bytes of ', charge, ' charged: ', &
                &real(traffic%peak_bytes(),dp) / real(charge,dp)
            call assert_true(traffic%peak_bytes() > 0_int64, label//': the device noted the library''s peak')
            call assert_true(traffic%peak_bytes() <= charge, label//': the forward pass''s peak is within the device''s charge')
            ! a step on the batch
            call assert_true(net%training_fits(NLARGE), label//': a step on the batch fits the budget')
            call net%train_batch(NLARGE, x, g, side, t, TEST_RATE, TEST_DECAY, loss, fm)
            call assert_int(NLARGE, net%card%tile, label//': the step''s batch is one tile')
            charge = budget%resident_bytes() + hhcnn_train_bytes(shape, NLARGE, nvox, ntaps)
            write(*,'(A,I0,A,I0,A,F6.3,A,F6.2)') '  a step: the library''s peak ', traffic%peak_bytes(), ' bytes of ', charge, ' charged: ', &
                &real(traffic%peak_bytes(),dp) / real(charge,dp), '; over the forward pass''s charge ', &
                &real(traffic%peak_bytes(),dp) / real(hhcnn_forward_bytes(shape, NLARGE),dp)
            call assert_true(net%card%peak_bound == hhcnn_train_bytes(shape, NLARGE, nvox, ntaps), label//': the charge recorded is the step''s')
            call assert_true(traffic%peak_bytes() <= charge, label//': the step''s peak is within the device''s charge')
        endif
        call net%kill
        call assert_true(budget%resident_bytes() == 0_int64, label//': the network gave its hold back')
        call budget%kill
    end subroutine test_memory

end submodule simple_hhcnn_device_tester
