#!/bin/bash

PATH=$PATH:$(pwd)

source hostlist.sh

# Define the VM names array
vms=($(echo "$hostlist" | awk '{print $2}'))

### Define the first manager IP to init the kubeadm cluster
IP_RANGE_MANAGER1="$(echo $IP_SUBNET | cut -d. -f1-3).101"

### Define the default directory gen
CURRENT_DIR=$(pwd)

BUTANE_AUTOGEN_DIR=$CURRENT_DIR/butane-autogen
BUTANE_STATIC_DIR=$CURRENT_DIR/butane-config
BUTANE_GENERATED_DIR=$CURRENT_DIR/butane-generated
IGNITION_DIR=$CURRENT_DIR/ignition

INTERFACE_NAME=eth0

if [[ $1 == "--init" ]];
then
# create the generated butane directory
mkdir -p $BUTANE_GENERATED_DIR $IGNITION_DIR

### Generate /etc/hosts seed config
bash ./scripts/hosts-generator.sh

### Generate ssh butane config
bash ./scripts/ssh-generator.sh

fi

for vm in ${vms[*]}; do 
    IP_ADDR="$(echo "$hostlist" | grep $vm | awk '{print $1}')"
    CIDR="$(echo $IP_SUBNET | cut -d'/' -f2)"

    echo "Generating ignition config for VM $vm with IP Address $IP_ADDR/$CIDR gateway $IP_GATEWAY"

    # Set node role to manager/worker
    SWARM_SERVER_STRING="manager"
    SWARM_MODE="manager"

    if [[ "$vm" == *"$SWARM_SERVER_STRING"*  ]]; then
    echo "Generating ignition config for $vm as docker swarm $SWARM_MODE node"
    else
    SWARM_MODE="worker"
    echo "Generating ignition config for $vm as docker swarm $SWARM_MODE node"
    fi

    if [[ "$IP_ADDR" == "$IP_RANGE_MANAGER1" ]]; then
        cat << EOF > $BUTANE_GENERATED_DIR/butane-$vm.yaml
        variant: fcos
        version: 1.5.0
        ignition:
            config:
                merge:
                - inline: |-
                    $(cat $BUTANE_STATIC_DIR/butane-common.yaml \
                        | sed "s+###INTERFACE###+$INTERFACE_NAME+g" \
                        | sed "s+###IP_GATEWAY###+$IP_GATEWAY+g" \
                        | sed "s+/###CIDR###+/$CIDR+g" \
                        | sed "s+###HOSTNAME###+$vm+g" \
                        | sed "s+###IP_ADDRESS###+$IP_ADDR+g" \
                        | butane)
                - inline: |-
                    $(cat $BUTANE_AUTOGEN_DIR/butane-ssh.yaml \
                        | butane)
                - inline: |-
                    $(cat $BUTANE_STATIC_DIR/butane-keepalived.yaml \
                        | sed "s+###INTERFACE###+$INTERFACE_NAME+g" \
                        | sed "s+###FLOATINGIP###+$IP_FLOATING+g" \
                        | sed "s+###KEEPALIVED_PRIORITY###+200+g" \
                        | butane)
                - inline: |-
                    $(cat $BUTANE_STATIC_DIR/butane-swarm-init.yaml \
                        | sed "s+###FLOATINGIP###+$IP_FLOATING+g" \
                        | sed "s+###IP_ADDRESS###+$IP_ADDR+g" \
                        | butane)
EOF

     elif [[ "$SWARM_MODE" == "manager"  ]]; then
        cat << EOF > $BUTANE_GENERATED_DIR/butane-$vm.yaml
        variant: fcos
        version: 1.5.0
        ignition:
            config:
                merge:
                - inline: |-
                    $(cat $BUTANE_STATIC_DIR/butane-common.yaml \
                        | sed "s+###INTERFACE###+$INTERFACE_NAME+g" \
                        | sed "s+###IP_GATEWAY###+$IP_GATEWAY+g" \
                        | sed "s+/###CIDR###+/$CIDR+g" \
                        | sed "s+###HOSTNAME###+$vm+g" \
                        | sed "s+###IP_ADDRESS###+$IP_ADDR+g" \
                        | butane)
                - inline: |-
                    $(cat $BUTANE_AUTOGEN_DIR/butane-ssh.yaml \
                        | butane)
                - inline: |-
                    $(cat $BUTANE_STATIC_DIR/butane-keepalived.yaml \
                        | sed "s+###INTERFACE###+$INTERFACE_NAME+g" \
                        | sed "s+###FLOATINGIP###+$IP_FLOATING+g" \
                        | sed "s+###KEEPALIVED_PRIORITY###+100+g" \
                        | butane)
                - inline: |-
                    $(cat $BUTANE_STATIC_DIR/butane-swarm-join-manager.yaml \
                        | sed "s+###FLOATINGIP###+$IP_FLOATING+g" \
                        | sed "s+###IP_ADDRESS###+$IP_ADDR+g" \
                        | butane)
EOF
    else
        cat << EOF > $BUTANE_GENERATED_DIR/butane-$vm.yaml
        variant: fcos
        version: 1.5.0
        ignition:
            config:
                merge:
                - inline: |-
                    $(cat $BUTANE_STATIC_DIR/butane-common.yaml \
                        | sed "s+###INTERFACE###+$INTERFACE_NAME+g" \
                        | sed "s+###IP_GATEWAY###+$IP_GATEWAY+g" \
                        | sed "s+/###CIDR###+/$CIDR+g" \
                        | sed "s+###HOSTNAME###+$vm+g" \
                        | sed "s+###IP_ADDRESS###+$IP_ADDR+g" \
                        | butane)
                - inline: |-
                    $(cat $BUTANE_AUTOGEN_DIR/butane-ssh.yaml \
                        | butane)
                - inline: |-
                    $(cat $BUTANE_STATIC_DIR/butane-swarm-join-worker.yaml \
                        | sed "s+###FLOATINGIP###+$IP_FLOATING+g" \
                        | butane)
EOF
    fi

    # Generate ignition file from compiled butane files
    butane --pretty $BUTANE_GENERATED_DIR/butane-$vm.yaml > $IGNITION_DIR/$vm.ign

    #Remove unused butane generated file
    rm -f $BUTANE_GENERATED_DIR/butane-$vm.yaml
done