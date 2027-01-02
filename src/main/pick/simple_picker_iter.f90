!@descr: particle picker iterator
module simple_picker_iter
use simple_core_module_api
use simple_parameters
use simple_picker_utils
use simple_cmdline,      only: cmdline
use simple_image,        only: image
use simple_pickref_bank, only: pickref_bank
use simple_pickref,      only: pickref
use simple_picksegdiam,  only: picksegdiam
use simple_pick_mic,     only: pick_mic
implicit none

public :: picker_iter
#include "simple_local_flags.inc"

private

type :: picker_iter
    type(image),       allocatable :: pickrefs(:)
    type(pickref_bank)             :: bank_coarse, bank_fine ! the references at the grids' samplings, made at the first micrograph
    ! the reference picker and the segmentation picker, each with its micrograph, made at the first micrograph it picks for
    ! every later one
    type(pickref),     allocatable :: refpicker
    type(pick_mic),    allocatable :: refmic
    type(picksegdiam), allocatable :: segpicker
    type(pick_mic),    allocatable :: segmic
    logical                        :: l_pickrefs_exist = .false.
  contains
    procedure          :: iterate
    procedure, private :: read_pickrefs
    procedure          :: kill
end type picker_iter

contains

    ! boxes: the box file's lines, x y box box a column
    subroutine iterate( self, params, cline, smpd, moviename_intg, dir_out, boxfile, thumb_den, nptcls_out, boxes )
        class(picker_iter),             intent(inout) :: self
        class(parameters),              intent(inout) :: params
        class(cmdline),                 intent(in)    :: cline
        real,                           intent(in)    :: smpd
        class(string),                  intent(in)    :: moviename_intg, dir_out
        class(string),                  intent(out)   :: boxfile, thumb_den
        integer,                        intent(out)   :: nptcls_out
        integer, allocatable, optional, intent(out)   :: boxes(:,:)
        logical :: l_append, l_roi
        l_append = .false.
        if( .not. file_exists(moviename_intg) ) write(logfhandle,*) 'inputted micrograph does not exist: ', moviename_intg%to_char()
        write(logfhandle,'(a,1x,a)') '>>> PICKING MICROGRAPH:', moviename_intg%to_char()
        if(params%append == 'yes') l_append = .true.
        select case(trim(params%picker))
            case('new')
                if( cline%defined('pickrefs') )then 
                    call self%read_pickrefs(params%pickrefs)
                    if( .not. allocated(self%refpicker) )then
                        l_roi = trim(params%pick_roi).eq.'yes'
                        allocate(self%refpicker, self%refmic)
                        call self%refpicker%new(params%particle_density, roi=l_roi, nboxes_max=params%nboxes_max,&
                            &thres=params%thres)
                        call self%refmic%new(params%pcontrast, backgr=l_roi .or. trim(params%backgr_subtr).eq.'yes')
                    endif
                    call exec_refpick(params, moviename_intg, boxfile, thumb_den, smpd, nptcls_out, self%refpicker,&
                        &self%refmic, self%pickrefs, self%bank_coarse, self%bank_fine, dir_out=dir_out, boxes=boxes)
                else if( cline%defined('moldiam') .or. cline%defined('multi_moldiams')  )then
                    call exec_gaupick(params, moviename_intg, boxfile, smpd, nptcls_out, dir_out=dir_out, boxes=boxes)
                else
                    THROW_HARD('New picker requires 2D references (pickrefs) or moldiam')
                endif
            case('segdiam')
                if( .not. allocated(self%segpicker) )then
                    allocate(self%segpicker, self%segmic)
                    call self%segpicker%new(params%moldiam_max)
                    call self%segmic%new(params%pcontrast, backgr=.true.)
                endif
                call exec_segdiampick(params, moviename_intg, boxfile, thumb_den, smpd, nptcls_out, self%segpicker,&
                    &self%segmic, dir_out=dir_out, boxes=boxes)
            case DEFAULT
                THROW_HARD('unsupported picker: '//trim(params%picker)//'; expected new|segdiam')
        end select
    end subroutine iterate

    subroutine read_pickrefs( self, pickrefs_fname )
        class(picker_iter), intent(inout) :: self
        class(string),      intent(in)    :: pickrefs_fname
        real    :: smpd
        integer :: ldim(3), nrefs, iref
        if( self%l_pickrefs_exist ) return
        if( file_exists(pickrefs_fname) )then
            call find_ldim_nptcls(pickrefs_fname, ldim, nrefs)
            smpd = find_img_smpd(pickrefs_fname)
            ldim(3) = 1
            allocate(self%pickrefs(nrefs))
            do iref = 1,nrefs
                call self%pickrefs(iref)%new(ldim, smpd)
                call self%pickrefs(iref)%read(pickrefs_fname, iref)
            end do
        else
            THROW_HARD('file '//pickrefs_fname%to_char()//' does not exist')
        endif
        self%l_pickrefs_exist = .true.
    end subroutine read_pickrefs

    subroutine kill( self )
        class(picker_iter), intent(inout) :: self
        integer :: iref
        if( self%l_pickrefs_exist )then
            do iref = 1,size(self%pickrefs)
                call self%pickrefs(iref)%kill
            enddo
            deallocate(self%pickrefs)
        endif
        call self%bank_coarse%kill
        call self%bank_fine%kill
        if( allocated(self%refpicker) )then
            call self%refpicker%kill
            call self%refmic%kill
            deallocate(self%refpicker, self%refmic)
        endif
        if( allocated(self%segpicker) )then
            call self%segpicker%kill
            call self%segmic%kill
            deallocate(self%segpicker, self%segmic)
        endif
        self%l_pickrefs_exist = .false.
    end subroutine kill

end module simple_picker_iter
