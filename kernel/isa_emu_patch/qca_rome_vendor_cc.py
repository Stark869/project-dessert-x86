#!/usr/bin/env python3
"""btusb: restore the vendor OGF that Qualcomm Rome firmware strips from CommandComplete.

QCA6174 / QCA9377 USB Bluetooth (Rome 0x302: Killer 1535 0cf3:e301, 0cf3:e500, Dell XPS 13 9360,
Vostro 3590; gbOS86 issue #128) answers Android's vendor command 0xfd57 (OGF 0x3f, OCF 0x157) with
a CommandComplete for 0x0157: the OGF bits are gone. Android Desktop's HCI HAL (bt_hcihal_desktop)
then reports "Opcode of pending command is Other(64855), but received Other(343)", sends hardware
error 0x35 and Bluetooth never turns on. 0cf3:e500 also sends that CommandComplete twice.

The issue's fix patches Google's libbthcihal.dylib.so at fixed offsets (one Google build only).
This does it in btusb instead, for BTUSB_QCA_ROME devices only: btusb_send_frame remembers the last
vendor command (OGF 0x3f) sent; a CommandComplete or CommandStatus whose opcode has OGF 0 and that
vendor command's OCF gets the OGF back (and clears it), and a second one with nothing pending (the
duplicate) is dropped. Every other event is passed on untouched. OGF 0 only holds NOP (0x0000), so
no real answer is changed. Usage: qca_rome_vendor_cc.py <kernel src>. Idempotent.
"""
import sys

MARK = "dessert: qca rome vendor cc"


def sub_once(s, old, new, what):
    if s.count(old) != 1:
        sys.exit(f"qca_rome_vendor_cc: anchor for {what} found {s.count(old)} times")
    return s.replace(old, new)


def main():
    path = sys.argv[1].rstrip("/") + "/drivers/bluetooth/btusb.c"
    s = open(path).read()
    if MARK in s:
        print("qca_rome_vendor_cc: already applied")
        return
    s = sub_once(s, "\tint (*recv_event)(struct hci_dev *hdev, struct sk_buff *skb);\n",
                 "\tint (*recv_event)(struct hci_dev *hdev, struct sk_buff *skb);\n"
                 f"\tu16 qca_vendor_pending;\t/* {MARK}: last OGF 0x3f command sent */\n",
                 "struct btusb_data")
    s = sub_once(s, """	switch (hci_skb_pkt_type(skb)) {
	case HCI_COMMAND_PKT:
		urb = alloc_ctrl_urb(hdev, skb);
		if (IS_ERR(urb))
			return PTR_ERR(urb);

		hdev->stat.cmd_tx++;
		return submit_or_queue_tx_urb(hdev, urb);
""", """	switch (hci_skb_pkt_type(skb)) {
	case HCI_COMMAND_PKT:
		if (skb->len >= 2) {	/* dessert: remembered for btusb_recv_evt_rome */
			struct btusb_data *bdata = hci_get_drvdata(hdev);
			u16 op = get_unaligned_le16(skb->data);

			if (bdata->recv_event == btusb_recv_evt_rome)
				WRITE_ONCE(bdata->qca_vendor_pending, (op >> 10) == 0x3f ? op : 0);
		}
		urb = alloc_ctrl_urb(hdev, skb);
		if (IS_ERR(urb))
			return PTR_ERR(urb);

		hdev->stat.cmd_tx++;
		return submit_or_queue_tx_urb(hdev, urb);
""", "btusb_send_frame")
    s = sub_once(s, "static int btusb_send_frame(struct hci_dev *hdev, struct sk_buff *skb)\n{",
                 f"""/* {MARK}: Rome firmware answers vendor command 0xfd57 with CommandComplete 0x0157 (OGF stripped),
 * sometimes twice. Give the opcode its OGF back when it matches the vendor command just sent; drop the
 * duplicate. Android's HCI HAL treats both as a hardware error (gbOS86 issue #128). */
static int btusb_recv_evt_rome(struct hci_dev *hdev, struct sk_buff *skb)
{{
	struct btusb_data *data = hci_get_drvdata(hdev);
	unsigned int off = 0;
	u16 op, pending;

	if (skb->len >= 5 && skb->data[0] == HCI_EV_CMD_COMPLETE)
		off = 3;
	else if (skb->len >= 6 && skb->data[0] == HCI_EV_CMD_STATUS)
		off = 4;
	if (!off)
		return hci_recv_frame(hdev, skb);
	op = get_unaligned_le16(skb->data + off);
	if (op == 0 || (op >> 10) != 0)
		return hci_recv_frame(hdev, skb);
	pending = READ_ONCE(data->qca_vendor_pending);
	if (pending && (pending & 0x03ff) == op) {{
		put_unaligned_le16(pending, skb->data + off);
		WRITE_ONCE(data->qca_vendor_pending, 0);
		bt_dev_warn_ratelimited(hdev, "vendor opcode 0x%4.4x restored from 0x%4.4x", pending, op);
		return hci_recv_frame(hdev, skb);
	}}
	if (!pending) {{
		bt_dev_warn_ratelimited(hdev, "duplicate vendor event for 0x%4.4x dropped", op);
		kfree_skb(skb);
		return 0;
	}}
	return hci_recv_frame(hdev, skb);
}}

static int btusb_send_frame(struct hci_dev *hdev, struct sk_buff *skb)
{{""", "btusb_recv_evt_rome")
    s = sub_once(s, """	if (id->driver_info & BTUSB_QCA_ROME) {
		data->setup_on_usb = btusb_setup_qca;
""", """	if (id->driver_info & BTUSB_QCA_ROME) {
		data->recv_event = btusb_recv_evt_rome;	/* dessert: vendor OGF fix */
		data->setup_on_usb = btusb_setup_qca;
""", "BTUSB_QCA_ROME probe")
    open(path, "w").write(s)
    print("qca_rome_vendor_cc: applied")


if __name__ == "__main__":
    main()
