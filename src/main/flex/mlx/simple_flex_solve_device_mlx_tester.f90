!@descr: White-box samples of the resident coupled solve for the double reference fixtures
submodule (simple_flex_solve_device_mlx) simple_flex_solve_device_mlx_tester
implicit none
#include "simple_local_flags.inc"

contains

    module subroutine test_solve_action( work, probe, response, pre, gram, folded )
        class(pcg_workspace),       intent(inout) :: work
        real, contiguous,           intent(in)    :: probe(:,:,:,:)
        real, contiguous,           intent(out)   :: response(:,:,:,:)
        real, contiguous, optional, intent(out)   :: pre(:,:,:,:), gram(:,:,:,:), folded(:,:,:,:)
        type(mlx_array) :: a, v
        real(real64)    :: start
        select type(w=>work)
            type is(coupled_workspace)
                start = omp_get_wtime()
                a = mlx_from(probe)
                call w%sent(size(probe),1,start)
                if( present(gram) )then
                    v = mlx_permute(w%gram,[4,1,2,3])
                    call w%fetch(v,gram,GPU_FETCHED_VOLUMES)
                endif
                if( present(folded) ) call w%fetch(w%b,folded,GPU_FETCHED_VOLUMES)
                v = w%apply(a,.false.)
                call w%fetch(v,response,GPU_FETCHED_VOLUMES)
                if( present(pre) )then
                    v = w%apply(a,.true.)
                    call w%fetch(v,pre,GPU_FETCHED_VOLUMES)
                endif
            class default
                THROW_HARD('expected a coupled FLEX device workspace')
        end select
    end subroutine test_solve_action

end submodule simple_flex_solve_device_mlx_tester
