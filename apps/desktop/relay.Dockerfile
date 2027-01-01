FROM scratch
COPY --chmod=755 desktop /desktop
ENTRYPOINT ["/desktop"]
