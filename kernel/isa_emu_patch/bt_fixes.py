#!/usr/bin/env python3
"""Bluetooth fixes for Android's stack. Run in dessert-kbuild:
    python3 kernel/isa_emu_patch/bt_fixes.py [KERNEL_SRC]        (default /build/src)
Only bluetooth.ko and btusb.ko change. Idempotent; an anchor that is not found exactly once aborts without touching that file.

1. bluetooth: some controllers without LE ISO support list "LE Read Buffer Size v2" (supported commands octet 41 bit 5) and then refuse it
   with Unknown HCI Command: Intel Wireless-AC 9560 (8087:0aaa) and Qualcomm WCN6855 (0489:e0d0). Linux only sends v2 to a controller with
   ISO (iso_capable(), hci_sync.c), but Google's stack, on the HCI user channel, sends it whenever the bit is set and aborts on the
   reply ("le_read_buffer_size_v2_handler: Complete view is invalid"): Bluetooth never turns on. Follow Linux's rule there too: clear the
   bit in the Read Local Supported Commands reply when the controller has no ISO, so the stack uses v1. Nothing else changes.
   The LE features are known by then: the user channel can only be opened after the kernel's own first setup of the controller.
   From sherazp995/gbos-x86 e4abf61 (works on their ThinkPad X13 Gen 2 AMD). CapivaOS fixes the same in its own Bluetooth stack
   (ed81b5b15, confirmed there on an IdeaPad with the 9560); ours is Google's, closed.
2. btusb: Barrot dongles (33fa:*) have no remote wakeup and do not answer HCI Reset after an autosuspend until they are replugged
   ("Opcode 0x1003 tx timeout"). Leave autosuspend off for that vendor only (CapivaOS 5a9fe178c turns it off for every adapter).
3. bluetooth: dongles sold as "CSR8510" (0a12:0001 clones) list commands they never answer, and answer nothing more after one of them.
   btusb_setup_csr() finds them and sets quirks, but Android's stack on the user channel does not see quirks: clear those commands in the
   Read Local Supported Commands reply (CapivaOS does it in its Bluetooth stack, their issue 513). The voice setting quirk is set for
   these clones only.
4. btusb: Intel AX201 (8087:0026) loses its firmware in S3 (DEEP_SLEEP); the reset-resume of the old device then costs about 22 s at every
   wake. Without USB persist it is found anew after a lost power session, and set up as at boot (gbOS issue 168). s2idle keeps the power
   session, so nothing changes there."""
import sys

root = (sys.argv[1] if len(sys.argv) > 1 else '/build/src').rstrip('/')


def edit(path, changes):
    p = root + '/' + path
    s = open(p).read()
    if 'dessert: ' + changes[0] in s:
        print('already applied: ' + changes[0])
        return
    for old, new in changes[1]:
        if s.count(old) != 1:
            sys.exit('ANCHOR NOT FOUND exactly once in ' + path + ': ' + old[:80])
        s = s.replace(old, new)
    open(p, 'w').write(s)
    print('applied: ' + changes[0])


edit('net/bluetooth/hci_core.c', ('hide LE Read Buffer Size v2 without ISO', [
    ('static void hci_rx_work(struct work_struct *work)\n{',
     '''/* dessert: hide LE Read Buffer Size v2 without ISO from the user channel. The Intel 9560 and WCN6855 list the command, refuse it,
 * and Android's stack aborts. Linux itself only uses it with ISO.
 */
static void hci_user_channel_fix_commands(struct hci_dev *hdev, struct sk_buff *skb)
{
	const size_t octet41 = HCI_EVENT_HDR_SIZE + sizeof(struct hci_ev_cmd_complete) + 1 + 41;

	if (hci_skb_pkt_type(skb) != HCI_EVENT_PKT || skb->len <= octet41 ||
	    skb->data[0] != HCI_EV_CMD_COMPLETE ||
	    get_unaligned_le16(skb->data + HCI_EVENT_HDR_SIZE + 1) != HCI_OP_READ_LOCAL_COMMANDS ||
	    iso_capable(hdev) || !(skb->data[octet41] & 0x20))
		return;
	skb->data[octet41] &= ~0x20;
	bt_dev_info(hdev, "hiding LE Read Buffer Size v2 from the user channel (no LE ISO support)");
}

static void hci_rx_work(struct work_struct *work)
{'''),
    ('''		if (atomic_read(&hdev->promisc)) {
			/* Send copy to the sockets */
			hci_send_to_sock(hdev, skb);
		}
''', '''		if (hci_dev_test_flag(hdev, HCI_USER_CHANNEL) &&
		    !test_bit(HCI_INIT, &hdev->flags))
			hci_user_channel_fix_commands(hdev, skb);

		if (atomic_read(&hdev->promisc)) {
			/* Send copy to the sockets */
			hci_send_to_sock(hdev, skb);
		}
'''),
]))

edit('drivers/bluetooth/btusb.c', ('Barrot dongles stay awake', [
    ('''	if (enable_autosuspend)
		usb_enable_autosuspend(data->udev);

	data->poll_sync''', '''	/* dessert: Barrot dongles stay awake: after an autosuspend they never answer HCI Reset again */
	if (enable_autosuspend &&
	    le16_to_cpu(data->udev->descriptor.idVendor) != 0x33fa)
		usb_enable_autosuspend(data->udev);

	data->poll_sync'''),
]))

edit('net/bluetooth/hci_core.c', ('hide the commands a CSR clone never answers', [
    ('static void hci_rx_work(struct work_struct *work)\n{',
     '''/* dessert: hide the commands a CSR clone never answers from the user channel, those btusb_setup_csr() sets quirks for:
 * delete stored link key, read and write default erroneous data reporting, read voice setting, read page scan type.
 */
static void hci_user_channel_csr_clone(struct hci_dev *hdev, struct sk_buff *skb)
{
	const size_t octet0 = HCI_EVENT_HDR_SIZE + sizeof(struct hci_ev_cmd_complete) + 1;

	if (!hci_test_quirk(hdev, HCI_QUIRK_BROKEN_READ_VOICE_SETTING) ||
	    hci_skb_pkt_type(skb) != HCI_EVENT_PKT || skb->len <= octet0 + 18 ||
	    skb->data[0] != HCI_EV_CMD_COMPLETE ||
	    get_unaligned_le16(skb->data + HCI_EVENT_HDR_SIZE + 1) != HCI_OP_READ_LOCAL_COMMANDS)
		return;
	skb->data[octet0 + 6] &= ~0x80;
	skb->data[octet0 + 9] &= ~0x04;
	skb->data[octet0 + 13] &= ~0x01;
	skb->data[octet0 + 18] &= ~0x0c;
	bt_dev_info(hdev, "CSR clone: hiding the commands it never answers from the user channel");
}

static void hci_rx_work(struct work_struct *work)
{'''),
    ('''		    !test_bit(HCI_INIT, &hdev->flags))
			hci_user_channel_fix_commands(hdev, skb);
''', '''		    !test_bit(HCI_INIT, &hdev->flags)) {
			hci_user_channel_fix_commands(hdev, skb);
			hci_user_channel_csr_clone(hdev, skb);
		}
'''),
]))

edit('drivers/bluetooth/btusb.c', ('AX201 without USB persist', [
    ('''	if (id->driver_info & BTUSB_INTEL_COMBINED) {
		err = btintel_configure_setup(hdev, btusb_driver.name);
''', '''	/* dessert: AX201 without USB persist: S3 takes its firmware, and a reset-resume of the old device costs 22 s */
	if (le16_to_cpu(data->udev->descriptor.idVendor) == 0x8087 &&
	    le16_to_cpu(data->udev->descriptor.idProduct) == 0x0026)
		data->udev->persist_enabled = 0;

	if (id->driver_info & BTUSB_INTEL_COMBINED) {
		err = btintel_configure_setup(hdev, btusb_driver.name);
'''),
]))
