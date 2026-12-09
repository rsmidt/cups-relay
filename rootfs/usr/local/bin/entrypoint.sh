#!/bin/sh
# Seed a writable CUPS config, declare exactly one queue, run cupsd in the
# foreground. The queue is written as printers.conf + PPD (no lpadmin), so
# no admin authentication is needed and the container stays declarative.
set -eu

: "${PRINTER_NAME:?PRINTER_NAME must be set}"
: "${PRINTER_URI:?PRINTER_URI must be set (e.g. ipp://printer.lan/ipp/print)}"
: "${PPD:?PPD must be set}"
PAGE_SIZE="${PAGE_SIZE:-A4}"
PRINTER_INFO="${PRINTER_INFO:-$PRINTER_NAME}"
PRINTER_LOCATION="${PRINTER_LOCATION:-}"

case "$PRINTER_NAME" in
  *[!A-Za-z0-9_-]*) echo "PRINTER_NAME may only contain letters, digits, '-' and '_'" >&2; exit 1 ;;
esac
[ -r "$PPD" ] || { echo "PPD not readable: $PPD" >&2; exit 1; }

if [ -z "${PRINTER_UUID:-}" ]; then
  PRINTER_UUID="$(cat /proc/sys/kernel/random/uuid)"
  echo "PRINTER_UUID not set, using random $PRINTER_UUID (set it to keep AirPrint clients stable)" >&2
fi

# /etc/cups, /var/spool/cups, /var/cache/cups and /run/cups are symlinks into
# the state volume; create their targets as ourselves so cupsd owns them.
state=/var/lib/cups-relay
[ -w "$state" ] || { echo "$state must be a writable volume" >&2; exit 1; }
mkdir -p "$state/etc" "$state/spool" "$state/cache" "$state/run"

etc=/etc/cups
mkdir -p "$etc/ppd" "$etc/ssl" /var/spool/cups/tmp /run/cups/certs

# Pristine package defaults first (mime types/convs etc.), then our config.
cp -R /usr/share/cups-relay-etc/. "$etc/"
cp /etc/cups-relay/cups-files.conf "$etc/cups-files.conf"
if [ -r /config/cupsd.conf ]; then
  cp /config/cupsd.conf "$etc/cupsd.conf"
else
  cp /etc/cups-relay/cupsd.conf "$etc/cupsd.conf"
fi

# PPD with the requested default page size.
sed -E \
  -e "s/^\*(DefaultPageSize|DefaultPageRegion|DefaultImageableArea|DefaultPaperDimension):.*/*\1: $PAGE_SIZE/" \
  "$PPD" > "$etc/ppd/$PRINTER_NAME.ppd"

make_model="$(sed -n 's/^\*NickName: *"\(.*\)"/\1/p' "$PPD" | head -n1)"

cat > "$etc/printers.conf" <<EOF
<DefaultPrinter $PRINTER_NAME>
PrinterId 1
UUID urn:uuid:$PRINTER_UUID
Info $PRINTER_INFO
Location $PRINTER_LOCATION
MakeModel $make_model
DeviceURI $PRINTER_URI
State Idle
StateTime 0
Accepting Yes
Shared Yes
JobSheets none none
QuotaPeriod 0
PageLimit 0
KLimit 0
OpPolicy default
ErrorPolicy retry-job
</DefaultPrinter>
EOF
chmod 0600 "$etc/printers.conf"

echo "cups-relay: queue '$PRINTER_NAME' -> $PRINTER_URI (PPD: $PPD, $PAGE_SIZE)" >&2
exec /usr/sbin/cupsd -f -c "$etc/cupsd.conf" -s "$etc/cups-files.conf"
