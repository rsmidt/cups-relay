# CUPS print relay: accepts IPP jobs (PDF, URF, JPEG) from AirPrint clients,
# renders them with Ghostscript and forwards PCL XL to the real printer.
#
# Runs fully unprivileged (uid 1000) on port 6310 with a read-only root
# filesystem; all writable state lives in /var/lib/cups-relay (one emptyDir /
# tmpfs at runtime) plus /tmp.

ARG DEBIAN_IMAGE=docker.io/debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

FROM ${DEBIAN_IMAGE}

RUN apt-get update \
  # Pull security fixes for packages already in the base image (libc, zstd, ...);
  # installing new packages alone would leave those at the snapshot version.
  && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
  && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
       cups \
       cups-daemon \
       cups-client \
       cups-core-drivers \
       cups-filters \
       cups-ipp-utils \
       ghostscript \
       tini \
  && rm -rf /var/lib/apt/lists/* \
  # ssl-cert (pulled in by CUPS) generates a snakeoil key pair at install time.
  # It is unused (no TLS) and must not ship in a public image.
  && rm -f /etc/ssl/private/ssl-cert-snakeoil.key /etc/ssl/certs/ssl-cert-snakeoil.pem \
  # Keep pristine defaults (mime types, etc.) to seed the writable /etc/cups.
  && cp -a /etc/cups /usr/share/cups-relay-etc \
  # All writable CUPS paths live below one volume (/var/lib/cups-relay). The
  # entrypoint creates the targets as uid 1000, so cupsd can chmod them even
  # when the volume itself is root-owned (Kubernetes emptyDir + fsGroup).
  && rm -rf /etc/cups /var/spool/cups /var/cache/cups /run/cups \
  && mkdir -p /var/lib/cups-relay \
  && ln -s /var/lib/cups-relay/etc /etc/cups \
  && ln -s /var/lib/cups-relay/spool /var/spool/cups \
  && ln -s /var/lib/cups-relay/cache /var/cache/cups \
  && ln -s /var/lib/cups-relay/run /run/cups \
  && groupadd --gid 1000 relay \
  && useradd --uid 1000 --gid 1000 --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin relay \
  && chown 1000:1000 /var/lib/cups-relay

COPY rootfs/ /

ENV PRINTER_NAME=printer \
    PRINTER_URI="" \
    PRINTER_INFO="" \
    PPD=/usr/share/ppd/cupsfilters/pxlcolor.ppd \
    PAGE_SIZE=A4

USER 1000:1000
EXPOSE 6310

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
