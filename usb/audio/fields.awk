# Set fields of an audio_config.xml, the file that tells Google's audio HAL which device plays or records what.
#   FIELDS='Speaker.PlaybackPCM=hw:PCH,0
#   HDMI2=' awk -f fields.awk audio_config.xml
# One change per line: SECTION.FIELD=VALUE, or SECTION= to leave the whole section out. Everything else is printed as it is.
BEGIN {
  n = split(ENVIRON["FIELDS"], change, "\n")
  for (i = 1; i <= n; i++) { at = index(change[i], "="); if (at) value[substr(change[i], 1, at - 1)] = substr(change[i], at + 1) }
}
{ tag = $0; sub(/^[ \t]*</, "", tag); sub(/>.*/, "", tag) }
!section && ((tag in value) || tag ~ /^(Speaker|Headphone|InternalMic|Mic|HDMI[0-9])$/) { section = tag }
section && (section "." tag) in value {
  # the text between the tags; not with sub(), where & has a meaning
  before = $0; sub(/>.*/, ">", before); after = $0; sub(/^[^>]*>[^<]*/, "", after)
  text = value[section "." tag]
  gsub(/&/, "\\&amp;", text); gsub(/</, "\\&lt;", text)
  $0 = before text after
}
!(section in value) { print }
tag == "/" section { section = "" }
