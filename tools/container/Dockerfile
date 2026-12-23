# The daemon is one static program, so its image holds that and the licenses.
#
#   tools/container/build.sh fluxd-rattle
#
# docs/USAGE.md describes the settings. A setting of `docker run -e` or of an app
# specification replaces the one here.
FROM scratch
COPY fluxd_rattle /fluxd-rattle
COPY licenses /licenses
ENV FLUXD_DATA=/data FLUXD_RPC=0.0.0.0:16124 FLUXD_API=0.0.0.0:8124
VOLUME /data
EXPOSE 16124 8124
STOPSIGNAL SIGTERM
ENTRYPOINT ["/fluxd-rattle"]
CMD ["run"]
