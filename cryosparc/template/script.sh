#!/usr/bin/env bash
set -x

module purge
module load apptainer

echo "=== SLURM_JOB_ID: [$SLURM_JOB_ID]"
# SLURM_JOB_GPUS=0 if job lands on first GPU, and SLURM_JOB_GPUS=1 if job lands on second GPU. (both SLURM_STEP_GPUS=0,1)
echo "=== SLURM_JOB_GPUS [$SLURM_JOB_GPUS]"

# TODO edit these variables as needed
#singularity_image="/uufs/chpc.utah.edu/common/home/u6047586/dor-hprc-ood-apps/cryosparc/INSTALL/cryosparc-v4.7.1-cuda128.sif"
singularity_image="/uufs/chpc.utah.edu/common/home/u6047586/dor-hprc-ood-apps/cryosparc/INSTALL/cryosparc-v4.7.1-cuda12+250814.sif"

#export SINGULARITYENV_MPLCONFIGDIR="$TMPDIR"
#export SINGULARITYENV_CRYOSPARC_IO_URING=false

# these do not require editing
export SINGULARITYENV_CRYOSPARC_LICENSE_ID=cd5d7832-ae84-11f0-b06a-df8cfaccd61d
#export SINGULARITYENV_CRYOSPARC_MASTER_HOSTNAME="localhost"
#export SINGULARITYENV_CRYOSPARC_HOSTNAME_CHECK="localhost"
#export SINGULARITYENV_CRYOSPARC_HEARTBEAT_SECONDS=600
#export SINGULARITYENV_CRYOSPARC_FORCE_HOSTNAME="true"

# database and log files are saved in .cryosparc-major.minor/ since not sure if major.minor version updgrade will affect database
##user_cryosparc_directory="/scratch/general/vast/$USER/.cryosparc-v4.7.1"
user_cryosparc_directory="$TMPDIR/.cryosparc-v4.7.1"

if [ ! -d "$user_cryosparc_directory" ]; then
    first_launch=true
    mkdir "$user_cryosparc_directory"
    mkdir "$user_cryosparc_directory/cryosparc_license"
    mkdir "$user_cryosparc_directory/cryosparc_cache"
    mkdir "$user_cryosparc_directory/cryosparc_database"
#    singularity exec -B $HOME/dor-hprc-ood-apps/cryosparc/false_db_auth_cryosparc_master_run_init_files-v4.7.1.tar.gz:/cryosparc_master_run_init_files-v4.7.1.tar.gz \
#    $singularity_image tar xzf /cryosparc_master_run_init_files-v4.7.1.tar.gz -C $user_cryosparc_directory
    singularity exec \
    $singularity_image tar xzf /cryosparc_master_run_init_files-v4.7.1.tar.gz -C $user_cryosparc_directory
fi

echo $SINGULARITYENV_CRYOSPARC_LICENSE_ID > $user_cryosparc_directory/cryosparc_license/license_id

################################################################################
# TODO this ssdquota section is specific to HPRC, update as needed
ssdpath="$TMPDIR"
# use a max of 1.4TB for quota which is the size of the $TMPDIR
#ssdquota=1400000
#quotamax=1400000
#if [ $ssdquota -gt $quotamax ]; then
#    ssdquota=$quotamax
#fi
echo "=== Using ssdpath: $ssdpath with max quota (MB) $ssdquota"
################################################################################

# Start CryoSPARC Server
echo "=== Starting CryoSPARC"

# select a random number between 39100 and 39990
#cryo_port=39$(shuf -i 10-99 -n 1)0
cryo_port=39500
export SINGULARITYENV_CRYOSPARC_BASE_PORT=$cryo_port
echo $SINGULARITYENV_CRYOSPARC_BASE_PORT

nvidia-smi
nvidia='--nv'
usegpu="--gpus $CUDA_VISIBLE_DEVICES"
echo "=== CUDA_VISIBLE_DEVICES: $CUDA_VISIBLE_DEVICES"
echo "=== SLURM_JOB_GPUS: $SLURM_JOB_GPUS"


# define the base command used to run cryosparcm commands
cryosparc_singularity_command="singularity exec --fakeroot $nvidia -B $user_cryosparc_directory/cryosparc_master/run:/cryosparc_master/run \
  -B $TMPDIR:/tmp -B /scratch \
  -B $user_cryosparc_directory/cryosparc_database:/cryosparc_database \
  -B $user_cryosparc_directory/cryosparc_cache:/cryosparc_cache \
  -B $user_cryosparc_directory/cryosparc_license:/cryosparc_license \
  -B $HOME/dor-hprc-ood-apps/cryosparc/supervisord.conf:/cryosparc_master/supervisord.conf \
$singularity_image"

# -B $HOME/dor-hprc-ood-apps/cryosparc/false_db_auth_cryosparc_master_run_init_files-v4.7.1.tar.gz:/cryosparc_master_run_init_files-v4.7.1.tar.gz \


echo $cryosparc_singularity_command

if [ -v first_launch ]; then
    # first launch order of commands
    echo "=== initializing first launch"
    $cryosparc_singularity_command cryosparcm start
    sleep 10
    $cryosparc_singularity_command cryosparcm checkdb
    $cryosparc_singularity_command cryosparcm createuser \
      --email "admin@cryo.edu" \
      --password "admin" \
      --username "admin" \
      --firstname "admin" \
      --lastname "admin"
    sleep 10
else
    $cryosparc_singularity_command cryosparcm stop
    sleep 10
    $cryosparc_singularity_command cryosparcm start database
    sleep 10
#    $cryosparc_singularity_command cryosparcm mongo
#nc -zv localhost 39400
#nc -zv localhost 39401
    $cryosparc_singularity_command cryosparcm fixdbport
    sleep 10
    $cryosparc_singularity_command cryosparcm restart
    sleep 10
    # clear previous worker node
    $cryosparc_singularity_command remove_hosts.sh
    sleep 10
    $cryosparc_singularity_command cryosparcm status
fi

sleep10
# connect current compute node
$cryosparc_singularity_command cryosparcw connect \
    --worker localhost \
    --master localhost \
    --port $cryo_port \
    --ssdpath /tmp \
    --cpus $SLURM_CPUS_ON_NODE \
    --lane default \
    --newlane \
    $usegpu

sleep 10

# update worker node with ssdquota since it doesn't work with the first connection command (maybe it does in newer versions)
$cryosparc_singularity_command cryosparcw connect \
    --cpus $SLURM_CPUS_ON_NODE \
    --port $cryo_port \
    --worker localhost \
    --master localhost \
    --update --ssdquota 14000

sleep 10
$cryosparc_singularity_command cryosparcm env
$cryosparc_singularity_command cryosparcm status


echo $cryo_port
#firefox --private-window localhost:$cryo_port
