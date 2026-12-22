"""battery.py enforcing|permissive: one boot, then the same function checks."""
import sys; sys.path.insert(0,'/home/david/project-dessert-x86-selinux/build')
from sel import *
mode=sys.argv[1]; d=disk('a.img'); off=q.gpt(d)['DESSERTSYS']
if mode=='enforcing':
    subprocess.run(['docker','run','--rm','-v',q.W+':/q','-v',R+'/build:/b:ro','alpine','sh','-c',"apk add -q mtools; echo 'drive x: file=\"/q/a.img\" offset=%d' >/tmp/m; export MTOOLSRC=/tmp/m; mcopy -o /b/pol/new.bin x:/dessert/sepolicy.trial; mcopy -o /b/hook-trial.sh x:/dessert/hook.sh"%off],check=True)
g=Guest(d,1,230,'early' if mode=='enforcing' else 'perm'); print('UP',g.up)
C=['id -Z; /system/bin/getenforce; ls -lZ /dev/dri /dev/fuse /dev/tty /dev/null /dev/block/loop6 2>&1; getprop sys.boot_completed; uptime',
 'dumpsys window | grep -E "mCurrentFocus|mAwake|screenState" | head -5; dumpsys power | grep -E "mWakefulness=" ; dumpsys SurfaceFlinger --list | wc -l',
 'service list | wc -l; cmd -l | wc -l',
 'for s in $(getprop | sed -n "s/^\\[init.svc.\\([^]]*\\)\\]: \\[restarting\\]/\\1/p"); do echo restarting $s; done; getprop | grep -c "init.svc.*running"',
 'pm list packages | wc -l; cmd package resolve-activity --brief -a android.settings.SETTINGS | tail -1',
 'am start -W -a android.settings.SETTINGS | grep -E "Status|Error|TotalTime"; sleep 6; dumpsys window | grep mCurrentFocus',
 'echo hi > /data/media/10/Download/t.txt; content query --uri content://settings/system --projection name | wc -l',
 'settings put global t_x 1; settings get global t_x; locksettings set-password --user 10 dessert4test; locksettings verify --user 10 --old dessert4test; locksettings clear --user 10 --old dessert4test',
 'dumpsys sensorservice | head -3; dumpsys media.camera | head -3; dumpsys audio | head -3; dumpsys wifi | head -2; dumpsys bluetooth_manager | head -4',
 'cmd package list packages -3 | wc -l; pm install -r /postinstall/dessert/dessert86-updater.apk',
 'ls /data/tombstones | wc -l; ls /data/anr | wc -l; dumpsys dropbox | grep -E "crash|watchdog|anr" | head -12',
 '/system/bin/ps -AZ | sed "s/:s0.*//" | awk "{print \\$1}" | sort | uniq -c | sort -rn | grep -E "shell|kernel|ksu|su$|init$"']
for c in C: print('$',c[:90],'\n'+g.sh(c,90)[:1500],flush=True)
g.screen('bat-'+mode)
print('POKE',poke([])); g.sh('sync')
os.makedirs('bat-'+mode,exist_ok=True)
for f in ('kmsg.log','logcat.txt','logcat.txt.01'): open('bat-'+mode+'/'+f,'w').write(q.guest_file(d,off,'/dessert/logs/boot-1/'+f))
print('DONE')
