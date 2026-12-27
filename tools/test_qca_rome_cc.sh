#!/bin/sh
# kernel/isa_emu_patch/qca_rome_vendor_cc.py: the btusb Rome event fix, compiled on the host with stubs and run
# against the cases from gbOS86 issue #128 (OGF-stripped CommandComplete/Status, the duplicate, normal events).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
command -v cc >/dev/null 2>&1 || { echo "SKIP: no C compiler"; exit 0; }
python3 - "$ROOT/kernel/isa_emu_patch/qca_rome_vendor_cc.py" "$T/h.c" <<'PY'
import sys, re
src = open(sys.argv[1]).read()
fn = re.search(r'static int btusb_recv_evt_rome.*?\n}}\n', src, re.S).group(0).replace('{{', '{').replace('}}', '}')
harness = r'''
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <assert.h>
typedef uint16_t u16; typedef uint8_t u8;
#define HCI_EV_CMD_COMPLETE 0x0e
#define HCI_EV_CMD_STATUS 0x0f
struct sk_buff { u8 data[16]; unsigned len; };
struct hci_dev { int x; };
struct btusb_data { u16 qca_vendor_pending; };
static struct btusb_data D; static int delivered, freed; static u8 last[16];
#define hci_get_drvdata(h) (&D)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x,v) ((x)=(v))
#define bt_dev_warn_ratelimited(h, ...) (printf(__VA_ARGS__), printf("\n"))
static u16 get_unaligned_le16(const u8*p){return p[0]|p[1]<<8;}
static void put_unaligned_le16(u16 v,u8*p){p[0]=v;p[1]=v>>8;}
static int hci_recv_frame(struct hci_dev*h,struct sk_buff*s){delivered++;memcpy(last,s->data,16);return 0;}
static void kfree_skb(struct sk_buff*s){freed++;}
'''
main = r'''int main(void){
  struct hci_dev h; struct sk_buff cc={{0x0e,4,1,0x57,0x01,0},6};
  D.qca_vendor_pending=0xfd57; btusb_recv_evt_rome(&h,&cc);
  assert(delivered==1 && last[3]==0x57 && last[4]==0xfd && D.qca_vendor_pending==0);
  struct sk_buff dup={{0x0e,4,1,0x57,0x01,0},6}; btusb_recv_evt_rome(&h,&dup); assert(freed==1&&delivered==1);
  struct sk_buff norm={{0x0e,4,1,0x03,0x0c,0},6}; btusb_recv_evt_rome(&h,&norm); assert(delivered==2&&last[4]==0x0c);
  struct sk_buff nop={{0x0e,3,1,0x00,0x00},5}; btusb_recv_evt_rome(&h,&nop); assert(delivered==3);
  D.qca_vendor_pending=0xfc1e; struct sk_buff other={{0x0e,4,1,0x57,0x01,0},6}; btusb_recv_evt_rome(&h,&other);
  assert(delivered==4 && last[4]==0x01 && D.qca_vendor_pending==0xfc1e);
  D.qca_vendor_pending=0xfd57; struct sk_buff cs={{0x0f,4,0,1,0x57,0x01},6}; btusb_recv_evt_rome(&h,&cs); assert(delivered==5&&last[5]==0xfd);
  struct sk_buff ev={{0x3e,3,2,0,0},5}; btusb_recv_evt_rome(&h,&ev); assert(delivered==6);
  puts("QCA_ROME_CC_TEST_PASS"); return 0; }
'''
open(sys.argv[2], 'w').write(harness + fn + main)
PY
cc -Wall -o "$T/h" "$T/h.c"
"$T/h" | tail -1
