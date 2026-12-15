#!/usr/bin/env python3
"""Offline public-preview checks. Does not open, scan, or write a Bluetooth device."""
import json, os, subprocess, tempfile, sys
from pathlib import Path
root=Path(__file__).resolve().parent.parent
jobs={
 'DeviceConfig':['DeviceConfig'],
 'AppControl':['DeviceConfig','Protocol','BatteryInfo','AppControlReadPlan'],
 'AppPulse':['DeviceConfig','Protocol','BatteryInfo','AppControlReadPlan','AppControlPulsePlan'],
 'Charging':['DeviceConfig','Protocol','BatteryInfo','AppControlReadPlan'],
 'Power':['PowerInsights'],
 'Handoff':['DeviceHandoffState'],
 'HandoffObservation':['HandoffObservation'],
 'DiscoveryObserver':['DeviceConfig','DiscoveryObservationModel'],
 'Sidebar':['SidebarPresentation','EdgeDockIntent','DockMicAction','EdgeDockLayout'],
 'CodexQuota':['DeviceConfig','CodexQuota'],
 'Transfers':['Protocol','WallpaperReadPlan','RecordingTransfers','RecordingListPlan','RecordingSpool','RecordingDownloadPlan'],
 'LC3Audio':['Protocol','WallpaperReadPlan','LC3AudioCodec','TXSettingsCodec','AudioRouting'],
}
with tempfile.TemporaryDirectory(prefix='micpro-public-tests-') as temporary:
 folder=Path(temporary);config=folder/'fixture.json'
 config.write_text(json.dumps({'bluetooth_address':'AA:BB:CC:DD:EE:01','serial_suffix':'TEST01','codex_quota_enabled':False}))
 selected=sys.argv[1:] or list(jobs)
 for name in selected:
  sources=jobs[name]
  print('Checking',name,flush=True)
  binary=folder/name
  subprocess.run(['swiftc','-module-cache-path',str(folder/'cache'),*[str(root/'Sources'/f'{s}.swift') for s in sources],str(root/'Tests'/name/'main.swift'),'-o',str(binary)],check=True)
  env=os.environ.copy();env['MICPRO_CONFIG']=str(folder/'missing.json' if name=='DeviceConfig' else config)
  subprocess.run([str(binary)],check=True,env=env)
 extra_flags=[]
 for candidate in (Path('/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins'),):
  if candidate.is_dir():
   extra_flags=['-plugin-path',str(candidate)]
   break
 if not extra_flags and Path('/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk').is_dir():
  extra_flags=['-sdk','/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk']
 subprocess.run(['swiftc','-typecheck',*extra_flags,'-module-cache-path',str(folder/'cache'),*[str(p) for p in sorted((root/'Sources').glob('*.swift'))],'-framework','AppKit','-framework','AudioToolbox','-framework','AVFoundation','-framework','Carbon','-framework','Charts','-framework','CoreBluetooth','-framework','CoreAudio','-framework','IOBluetooth','-framework','ServiceManagement','-framework','SwiftUI'],check=True)
print('PASS: checked '+', '.join(selected)+' and full-source typecheck')
