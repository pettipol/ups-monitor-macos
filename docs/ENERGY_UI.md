# Energy Estimate UI

In the managed USB profile the app integrates valid active-power samples
for the selected UPS. It shows estimated Wh and the time between accepted
observations of active power. The timestamps come from the reader. Delayed
screen updates do not change the duration of those intervals. A missing interval contributes neither Wh nor
covered time. Stop retains the completed session's estimate. A new session
starts a new estimate. The medium widget includes the estimate and coverage
when they are available. Its capture time and stale indication remain visible.

`UPSEnergySummaryView` is a pure presentation of the two in-memory
`MonitorEnergyEstimate` values supplied by its caller. It performs no reads,
integration, persistence, or export itself. The channel names are `Input` and
`UPS`; the latter is not described as a physical output-location measurement.

Energy appears in Wh only when a finite nonnegative estimate and positive finite
covered duration exist. Missing or invalid energy is shown as unavailable, never
as zero. Zero Wh remains visible when the tracker reports covered time. Extreme
finite values use compact scientific notation. Each row keeps tracker state, covered
seconds, break count, watt provenance, and accepted sample dates visible, and
labels the value as estimated. It does not infer coverage percentages or claim
continuous measurement between dates.

Rows expose a combined VoiceOver label containing channel, state, Wh, coverage,
provenance, and sample dates. Nonfinite or reversed sample dates are shown as
unavailable. Export and reset controls have explicit accessible labels; reset
opens a confirmation dialog before invoking its callback.

Reset requires confirmation. Export and reset are optional `@MainActor`
callbacks; the parent owns their effects and the view does not construct or
write an export payload. Tests exercise formatting and stored view inputs only;
they do not constitute visual-layout verification.
