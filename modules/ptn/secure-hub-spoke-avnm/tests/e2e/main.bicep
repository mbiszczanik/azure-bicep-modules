metadata name = 'End-to-end acceptance'
metadata description = 'The pattern with one hub, one spoke and a probe VM in each. Deployed by tools/e2e.sh into a deployment stack; never deploy it into a shared resource group.'

targetScope = 'resourceGroup'

@description('Required. Run identifier, written to the e2eRunId tag of every resource.')
param runId string

@description('Required. SSH public key of the throwaway VM administrator. No inbound SSH is opened.')
param sshPublicKey string

@description('Optional. Administrator name of the probe VMs.')
param adminUsername string = 'e2eadmin'

@description('Optional. Location for all resources.')
param location string = resourceGroup().location

@description('Optional. Size of the two probe VMs.')
param vmSize string = 'Standard_B2ats_v2'

var namePrefix = 'e2e-${runId}'
var tags = {
  e2eRunId: runId
}
var listenPort = 8080

module hubSpoke '../../main.bicep' = {
  name: 'e2e-hub-spoke'
  params: {
    namePrefix: namePrefix
    location: location
    tags: tags
    hubAddressPrefixes: ['10.200.0.0/24']
    hubSubnets: [
      {
        name: 'shared'
        addressPrefix: '10.200.0.0/26'
      }
    ]
    spokes: [
      {
        name: 'app'
        addressPrefixes: ['10.201.0.0/24']
        subnets: [
          {
            name: 'workload'
            addressPrefix: '10.201.0.0/26'
          }
        ]
      }
    ]
    networkManagerScopes: {
      subscriptions: [subscription().id]
    }
    enableTelemetry: false
  }
}

// index 0 is the hub, index 1 the spoke
var vmNames = ['${namePrefix}-hub-vm', '${namePrefix}-spoke-vm']
// the listener the spoke probes; python3 ships with the image, so nothing is downloaded
var customData = [
  '#cloud-config\nruncmd:\n  - [systemd-run, --unit=e2e-listener, python3, -m, http.server, "${listenPort}"]\n'
  '#cloud-config\n'
]

// Explicit outbound for the Run Command agent; a Standard public IP accepts no inbound traffic the NSG does not allow.
resource publicIps 'Microsoft.Network/publicIPAddresses@2024-05-01' = [
  for name in vmNames: {
    name: '${name}-pip'
    location: location
    tags: tags
    sku: {
      name: 'Standard'
    }
    properties: {
      publicIPAllocationMethod: 'Static'
    }
  }
]

resource nics 'Microsoft.Network/networkInterfaces@2024-05-01' = [
  for (name, i) in vmNames: {
    name: '${name}-nic'
    location: location
    tags: tags
    properties: {
      ipConfigurations: [
        {
          name: 'ipconfig1'
          properties: {
            privateIPAllocationMethod: 'Dynamic'
            subnet: {
              id: i == 0
                ? resourceId('Microsoft.Network/virtualNetworks/subnets', '${namePrefix}-hub-vnet', 'shared')
                : resourceId('Microsoft.Network/virtualNetworks/subnets', '${namePrefix}-app-vnet', 'workload')
            }
            publicIPAddress: {
              id: publicIps[i].id
            }
          }
        }
      ]
    }
    dependsOn: [hubSpoke]
  }
]

resource virtualMachines 'Microsoft.Compute/virtualMachines@2024-07-01' = [
  for (name, i) in vmNames: {
    name: name
    location: location
    tags: tags
    properties: {
      hardwareProfile: {
        vmSize: vmSize
      }
      osProfile: {
        computerName: i == 0 ? 'hub' : 'spoke'
        adminUsername: adminUsername
        customData: base64(customData[i])
        linuxConfiguration: {
          disablePasswordAuthentication: true
          ssh: {
            publicKeys: [
              {
                path: '/home/${adminUsername}/.ssh/authorized_keys'
                keyData: sshPublicKey
              }
            ]
          }
        }
      }
      storageProfile: {
        imageReference: {
          publisher: 'Canonical'
          offer: 'ubuntu-24_04-lts'
          sku: 'server'
          version: 'latest'
        }
        osDisk: {
          createOption: 'FromImage'
          deleteOption: 'Delete'
          managedDisk: {
            storageAccountType: 'Standard_LRS'
          }
        }
      }
      networkProfile: {
        networkInterfaces: [
          {
            id: nics[i].id
          }
        ]
      }
    }
  }
]

@description('The network manager that holds the configurations to commit.')
output networkManagerName string = hubSpoke.outputs.networkManagerName

@description('The resource ID of the network manager.')
output networkManagerResourceId string = hubSpoke.outputs.networkManagerResourceId

@description('The private IP address the spoke probes.')
output hubPrivateIp string = nics[0].properties.ipConfigurations[0].properties.privateIPAddress

@description('The VM the probe runs on.')
output spokeVmName string = vmNames[1]

@description('The port the hub VM listens on.')
output probePort int = listenPort
