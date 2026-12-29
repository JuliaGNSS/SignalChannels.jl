# Changelog

# [8.0.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v7.0.1...v8.0.0) (2026-12-29)


* feat!: add file readers for several bands, 8-bit samples and replay ([b4a610c](https://github.com/JuliaGNSS/SignalChannels.jl/commit/b4a610ce703efab0abe487cbcb302a5bdf2f586e))
* feat!: make SignalChannel an AbstractChannel of its matrices ([6813e64](https://github.com/JuliaGNSS/SignalChannels.jl/commit/6813e64914f92239436f5d217824e566f1fb329f))
* feat!: replace PipeChannels with Base.Channel ([a18cbfd](https://github.com/JuliaGNSS/SignalChannels.jl/commit/a18cbfdb5e620b6505239e7d9f7a5b353a342b22))
* refactor!: spell out the sampling_frequency keyword everywhere ([4168176](https://github.com/JuliaGNSS/SignalChannels.jl/commit/4168176a318c2c43955be42f15fc29c1ebc68a39))


### Bug Fixes

* pass on only the samples that an SDR read returned ([beb1993](https://github.com/JuliaGNSS/SignalChannels.jl/commit/beb1993b156cdb0d89cb274960832be3145340e3))


### Features

* add a pool of reusable buffers for producers ([1efd047](https://github.com/JuliaGNSS/SignalChannels.jl/commit/1efd0476cd448bd2eef968925a0202ea9a8c038a))


### BREAKING CHANGES

* The keyword sampling_freq of sdr_periodogram_liveplot and
sdr_record_to_file is called sampling_frequency.

Co-Authored-By: Claude Code <noreply@anthropic.com>
* read_from_file reuses its matrices: a chunk is overwritten
after the next one is taken. Pass reuse_buffers=false if the consumer keeps
chunks, e.g. with collect, tee or membuffer.

Co-Authored-By: Claude Code <noreply@anthropic.com>
* SignalChannel{T,N,M} is a subtype of AbstractChannel{M}
instead of AbstractChannel{T}. A method for AbstractChannel{ComplexF32},
for example, no longer accepts a SignalChannel{ComplexF32}: use
AbstractChannel{<:AbstractMatrix{ComplexF32}} or SignalChannel{ComplexF32}
instead.

Co-Authored-By: Claude Code <noreply@anthropic.com>
* PipeChannel is no longer exported and the field
`channel` of a SignalChannel is a Base.Channel, which has no batch
methods: call `put!(chan, buffers)` instead of
`put!(chan.channel, buffers)`. A SignalChannel of size 0 is unbuffered
instead of throwing an ArgumentError.

Co-Authored-By: Claude Code <noreply@anthropic.com>

## [7.0.1](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v7.0.0...v7.0.1) (2026-09-30)

No changes to the package. Replaces the accidental 8.0.0 release.

# [7.0.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v6.2.2...v7.0.0) (2026-07-13)


* feat!: default to Matrix buffers with optional backing array type ([dfd1e97](https://github.com/JuliaGNSS/SignalChannels.jl/commit/dfd1e976b2e179a3bcbafe64f0b6cf3d0dd524bf))


### Bug Fixes

* require PipeChannels 1.0.1 for the iterate/close race fix ([a49755e](https://github.com/JuliaGNSS/SignalChannels.jl/commit/a49755e7bd3cb7329ed8866459ea5b927f64821d))
* store matching buffers by reference in put! (zero-copy) ([502e88b](https://github.com/JuliaGNSS/SignalChannels.jl/commit/502e88b981814bc7f55bdbe005f106a3920a836a))


### BREAKING CHANGES

* SignalChannel is now SignalChannel{T,N,M}; the default eltype
is Matrix{T} instead of FixedSizeMatrixDefault{T}. Code relying on take!
returning a FixedSizeMatrixDefault must construct channels with the explicit
backing type SignalChannel{T,N,FixedSizeMatrixDefault{T}} or adapt to Matrix{T}.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>

## [6.2.2](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v6.2.1...v6.2.2) (2026-02-17)


### Bug Fixes

* return input channel directly when rechunk size matches ([89f2ba6](https://github.com/JuliaGNSS/SignalChannels.jl/commit/89f2ba63a11e2837a722021a7056901195dfd982))

## [6.2.1](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v6.2.0...v6.2.1) (2026-02-10)


### Bug Fixes

* use eager value reading in channel_combine tests ([92dae31](https://github.com/JuliaGNSS/SignalChannels.jl/commit/92dae31871f0b8de1ed2a67e3e2f9c5fada89e68))

# [6.2.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v6.1.0...v6.2.0) (2026-02-10)


### Features

* add mux and add functions for combining SignalChannels ([83a47fb](https://github.com/JuliaGNSS/SignalChannels.jl/commit/83a47fb80e6229596ab265bb167bc934ac92559b))

# [6.1.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v6.0.0...v6.1.0) (2026-01-23)


### Features

* add Val{N} parameter to tee for N-way channel splitting ([38a9f0a](https://github.com/JuliaGNSS/SignalChannels.jl/commit/38a9f0a2bad31396c64163dd9a685bb3bb6d8448))

# [6.0.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v5.0.0...v6.0.0) (2026-01-08)


* refactor!: make SignalChannel{T,N} with compile-time channel count ([afdebd7](https://github.com/JuliaGNSS/SignalChannels.jl/commit/afdebd70b8f400a98b00c7fb99fa54f9839d5f6e))


### Bug Fixes

* update soapysdr_ext.jl test to use new SignalChannel{T,N} API ([ebd2b52](https://github.com/JuliaGNSS/SignalChannels.jl/commit/ebd2b52aa9da3ff7e3c3d413a3c935cc8ff92170))


### Features

* integrate rechunk into stream_data for flexible chunk sizes ([b385343](https://github.com/JuliaGNSS/SignalChannels.jl/commit/b38534399ca96ffab3bc5120ee66f1aec8c5aad3))


### BREAKING CHANGES

* SignalChannel API changed from runtime to compile-time
channel count parameter.

Before: SignalChannel{T}(num_samples, num_channels, buffer_size)
After:  SignalChannel{T,N}(num_samples, buffer_size)

This enables:
- Zero-allocation rechunking via compile-time loop unrolling
- Full type specialization throughout the signal processing pipeline
- ~2000 M samples/s throughput in benchmarks

Changes:
- SignalChannel{T} now defaults to SignalChannel{T,1}
- Added num_antenna_channels(chan) accessor function
- Updated RechunkState to use SignalChannel{T,N} type parameter
- Added compile-time API detection in benchmarks for backward compat
- Updated all tests and extensions for new API

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>

# [5.0.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v4.0.1...v5.0.0) (2026-01-05)


* refactor!: use PipeChannel instead of Channel for lock-free performance ([a151677](https://github.com/JuliaGNSS/SignalChannels.jl/commit/a15167719a8c1cc08a5574ceab03b0c2ba560fae))


### BREAKING CHANGES

* SignalChannel now uses PipeChannel internally instead of
Julia's built-in Channel. This provides zero-allocation performance in the
hot path but requires exactly one producer and one consumer thread.

Changes:
- SignalChannel now wraps PipeChannel instead of Channel
- Default buffer size changed from 0 to 16 (PipeChannel requires positive capacity)
- Removed rechunk_lockfree (now redundant since rechunk is lock-free)
- Removed locking methods (lock, unlock, trylock) as PipeChannel is lock-free
- Updated all tests and benchmarks to use PipeChannel for generic channel tests
- Added PACKAGE_VERSION support in benchmarks for version-aware testing
- PipeChannel now subtypes AbstractChannel{T} for compatibility

## [4.0.1](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v4.0.0...v4.0.1) (2026-01-05)


### Bug Fixes

* **benchmark:** use FixedSizeMatrixDefault to avoid put! conversion allocations ([c002824](https://github.com/JuliaGNSS/SignalChannels.jl/commit/c002824bfccdf177c824f19171f5f749aed2ed8e))

# [4.0.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.9...v4.0.0) (2025-12-19)


* refactor!: remove put_or_close! in favor of bind for error propagation ([24c4f3f](https://github.com/JuliaGNSS/SignalChannels.jl/commit/24c4f3f87704ec9812041bbadd380c3c9b88ac12))


### BREAKING CHANGES

* put_or_close! is no longer exported. Use plain put!
instead - bind() handles error propagation when downstream closes.

The put_or_close! function was redundant - bind(in, task) already
handles error propagation when a processing task fails due to a
closed downstream channel. Simplified tee, rechunk, and membuffer
to use plain put! calls.

Added test verifying that errors propagate upstream via bind when
a downstream channel is closed.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>

## [3.0.9](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.8...v3.0.9) (2025-12-15)


### Bug Fixes

* buffer pool aliasing bug in rechunk and stream_data ([4ab734e](https://github.com/JuliaGNSS/SignalChannels.jl/commit/4ab734e8ea6c9978a60bc37ac99c17eecae92812))

## [3.0.8](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.7...v3.0.8) (2025-12-12)


### Bug Fixes

* propagating errors ([279ee1d](https://github.com/JuliaGNSS/SignalChannels.jl/commit/279ee1da3d170de4781873851d2d4781c18910f8))

## [3.0.7](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.6...v3.0.7) (2025-12-12)


### Bug Fixes

* properly close upstream channels and drain incoming channel ([96b9104](https://github.com/JuliaGNSS/SignalChannels.jl/commit/96b9104bfee513f71ce0a58c17f38c8e7fdd5f78))

## [3.0.6](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.5...v3.0.6) (2025-12-11)


### Performance Improvements

* add benchmark for signal channel ([fd0d739](https://github.com/JuliaGNSS/SignalChannels.jl/commit/fd0d73928effc9647e2d9bb9ea9773a8c542da57))

## [3.0.5](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.4...v3.0.5) (2025-12-10)


### Bug Fixes

* show warnings when writing to file ([8a6f9c4](https://github.com/JuliaGNSS/SignalChannels.jl/commit/8a6f9c4792502ee4e7672f5d5ee02ba36a458749))

## [3.0.4](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.3...v3.0.4) (2025-12-10)


### Performance Improvements

* add benchmark for tee ([66b8acf](https://github.com/JuliaGNSS/SignalChannels.jl/commit/66b8acf5f67bafac9cb234169d647eb561075b64))

## [3.0.3](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.2...v3.0.3) (2025-12-10)


### Performance Improvements

* improve performance of rechunk ([487cb1f](https://github.com/JuliaGNSS/SignalChannels.jl/commit/487cb1f289257f8be75a4943057b382df2f38724))

## [3.0.2](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.1...v3.0.2) (2025-12-10)


### Performance Improvements

* add benchmark script for rechunk ([3a4ce47](https://github.com/JuliaGNSS/SignalChannels.jl/commit/3a4ce473c04c13fa49cfa1c546e47a5a38ebb102))

## [3.0.1](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v3.0.0...v3.0.1) (2025-12-07)


### Bug Fixes

* reduce allocations in SoapySDR stream hot paths ([d971224](https://github.com/JuliaGNSS/SignalChannels.jl/commit/d9712241ce711745577e2296eba12a1fa8e70e6f))

# [3.0.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v2.0.0...v3.0.0) (2025-12-07)

# [2.0.0](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v1.0.2...v2.0.0) (2025-12-04)


* feat!: replace [@warn](https://github.com/warn) in hot loops with warning channel ([44794e0](https://github.com/JuliaGNSS/SignalChannels.jl/commit/44794e062622f1684982e315f305c0fb18fa0233))


### BREAKING CHANGES

* stream_data now returns a tuple instead of a single value.
- RX stream_data returns (signal_channel, warning_channel) instead of signal_channel
- TX stream_data returns (task, warning_channel) instead of task

Changes:
- Add StreamWarning struct to hold warning info (type, time, error code)
- Add push_warning! helper that silently drops if channel is full
- Update periodogram_liveplot to accept optional warning_channel
- Remove consume_channel_with_warnings (no longer needed)
- Update convenience functions and tests for new API

This avoids the performance overhead of @warn in the hot read/write
loops while still making warnings accessible to callers.

🤖 Generated with [Claude Code](https://claude.com/claude-code)

Co-Authored-By: Claude <noreply@anthropic.com>

## [1.0.2](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v1.0.1...v1.0.2) (2025-12-01)


### Bug Fixes

* tasks should only be bound to out channels ([619f82c](https://github.com/JuliaGNSS/SignalChannels.jl/commit/619f82c8dad8f0ebd57d8c400e6e92b6695c4360))

## [1.0.1](https://github.com/JuliaGNSS/SignalChannels.jl/compare/v1.0.0...v1.0.1) (2025-11-28)


### Bug Fixes

* add SoapySDR as weakdep for proper extension loading ([9a3648b](https://github.com/JuliaGNSS/SignalChannels.jl/commit/9a3648b2ff6b255c8c0fd3b89285cd603d9d9d78))
* pass Ref{Cint} instead of nothing to SoapySDRDevice_writeStream ([a3b97ba](https://github.com/JuliaGNSS/SignalChannels.jl/commit/a3b97ba15e2eac00761649ebce10c38a36f715ce))

# 1.0.0 (2025-11-28)


### Bug Fixes

* make api more general ([fa676c5](https://github.com/JuliaGNSS/SignalChannels.jl/commit/fa676c514f36254f279adde841aa8ec1e2b92df8))
