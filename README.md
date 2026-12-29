# SignalChannels.jl

A Julia package for streaming signal processing with multi-channel support. SignalChannels provides type-safe channel abstractions and utilities for handling matrix-shaped data streams from various sources including SDR hardware, files, and synthetic signal generators.

## Features

- **SignalChannel**: Type-safe channels that enforce matrix dimensions for multi-antenna/multi-channel data
- **Channel Utilities**: Tools for consuming, splitting (tee), rechunking, and file I/O
- **Stream Utilities**: Helpers for generating and buffering signal streams
- **Periodogram Analysis**: Real-time spectrum analysis with live visualization and warning capture
- **SoapySDR Extension**: Optional integration with SoapySDR for SDR recording and real-time streaming
- **Thread-Safe**: Built on Julia's native concurrency primitives
- **Flexible Sources**: Works with SDR hardware, file streams, or programmatically generated signals

## Installation

```julia
using Pkg
Pkg.add(url="https://github.com/JuliaGNSS/SignalChannels.jl.git")
```

## Terms

- **Channel**: a queue between two tasks, as Julia's `Channel`. Not a tracking channel of a GNSS receiver.
- **Antenna channel**: the samples of one antenna, one column of a chunk.
- **Chunk**: a matrix of consecutive samples, `num_samples` × number of antenna channels. Called *buffer* where its memory is meant.
- **Band**: the samples of one RF front-end band, with a `SignalChannel` of its own.

## Quick Start

### Creating a SignalChannel

```julia
using SignalChannels

# Create a channel for 1024 samples across 4 antenna channels
chan = SignalChannel{ComplexF32,4}(1024)

# Producer task
@async begin
    for i in 1:10
        data = rand(ComplexF32, 1024, 4)
        put!(chan, data)
    end
    close(chan)
end

# Consumer
for data in chan
    # Process each 1024x4 matrix
    println("Received $(size(data)) matrix")
end
```

### Backing array type

By default a `SignalChannel` stores buffers as plain `Matrix{T}` (Julia's built-in
dense array), so you can `put!` ordinary matrices directly. The backing matrix type
is a type parameter, so you can opt into another `AbstractMatrix{T}` when you want its
semantics — for example `FixedSizeArrays.FixedSizeMatrixDefault{T}`, which guarantees
buffer dimensions cannot change after creation:

```julia
using FixedSizeArrays: FixedSizeMatrixDefault

# 4 antenna channels, 1024 samples, backed by FixedSizeMatrixDefault
chan = SignalChannel{ComplexF32,4,FixedSizeMatrixDefault{ComplexF32}}(1024)
```

The channel only ever passes references to buffers, so the backing type has no
measurable effect on channel throughput — choose it for the semantics you want, not
for speed. Transforms like `rechunk`, `mux`, and `add` preserve the backing type of
their input channel.

### Rechunking

```julia
# Convert 512-sample chunks to 2048-sample chunks
input = SignalChannel{ComplexF32,4}(512)
output = rechunk(input, 2048)
```

### Tee (Split) a Stream

```julia
input = SignalChannel{ComplexF32,4}(1024)
out1, out2 = tee(input)

# Both out1 and out2 receive the same data
```

### File I/O

```julia
# Writing to files
chan = SignalChannel{ComplexF32,4}(1024)
write_to_file(chan, "/home/user/data_path_")
# Creates: /home/user/data_path_ComplexF321.dat, /home/user/data_path_ComplexF322.dat, etc.

# Reading from files
output_chan = read_from_file("/home/user/data_path_", 1024, 4; T=ComplexF32)
for data in output_chan
    # Process data
end
```

`read_files` reads files with any name, one per antenna channel, `read_multiband_files` several
frequency bands aligned in time, and `read_uint8_iq_file` interleaved 8-bit offset-binary I/Q
samples (e.g. from an RTL-SDR). They can stop early, replay in real time and decode custom
sample formats:

```julia
# Two antenna channels, replayed at the pace of the recording
chan = read_files(["ant1.dat", "ant2.dat"], 4096; type=ComplexF32, sampling_frequency=5e6u"Hz")

# One channel per frequency band. Consume them in lock-step
band1, band2 = read_multiband_files(["band1.dat", "band2.dat"], 4096)
```

All file readers reuse their buffers: a chunk is overwritten after the next one is taken. Pass
`reuse_buffers=false` if the consumer holds on to chunks, as `collect` and `tee` do, see the
next section.

### Reusing Buffers

A producer that allocates a new matrix for every chunk keeps the garbage collector busy.
`BufferPool` gives it a fixed set of buffers to cycle through instead, sized to the channel:

```julia
chan = SignalChannel{ComplexF32,4}(1024; spawn=true) do out
    pool = BufferPool(out)
    for i in 1:100
        buffer = next_buffer!(pool)
        fill!(buffer, i)  # overwrite the whole buffer, it holds old data
        put!(out, buffer) # put it before asking for the next one
    end
end
```

Buffers are passed by reference and overwritten later. So the channel must have a single
consumer that is **done with a buffer before it takes the next one**. A `for` loop,
`write_to_file`, `calculate_periodogram`, `mux`, `add` and `rechunk` to a different chunk size
are fine. `collect`, `tee`, `membuffer` and taking several buffers at once are not: they hold
on to buffers, which would then change under their hands. `copy` what you need to keep.

### Buffering for Real-Time Applications

```julia
# Add buffering to handle bursty data
buffered = membuffer(input_chan, 32)  # Buffer up to 32 matrices
```

### SoapySDR Integration (Extension)

When you have SoapySDR.jl installed, SignalChannels automatically loads additional functionality for streaming from SDR hardware.

**Note:** The SoapySDR extension requires Julia to be started with multiple threads (`julia --threads=auto` or set `JULIA_NUM_THREADS=auto`).

```julia
using SignalChannels
using SoapySDR  # Extension loads automatically
using Unitful

# Configure SDR channel with SDRChannelConfig
config = SDRChannelConfig(
    sample_rate = 2.5e6u"Hz",
    frequency = 1.5e9u"Hz",
    gain = 40u"dB"
)

# Stream a fixed number of samples
data_channel, warning_channel = stream_data(first(Devices()), config, 10_000_000)

# Or use an Event to control streaming duration
stop_event = Base.Event()
data_channel, warning_channel = stream_data(first(Devices()), config, stop_event)

# Process data
for data in data_channel
    # Process SDR data
    if should_stop
        notify(stop_event)
        break
    end
end
```

### High-Level SDR Functions

For common SDR workflows, use these convenience functions:

```julia
using SignalChannels
using SoapySDR

# Quick spectrum analysis with live plot
sdr_periodogram_liveplot(
    center_freq = 1.57542e9u"Hz",
    sampling_frequency = 5e6u"Hz",
    gain = 50u"dB"
)

# Record SDR data directly to file
sdr_record_to_file(
    "my_recording",
    num_samples = 10_000_000,
    center_freq = 2.4e9u"Hz"
)
```

The extension provides:
- `SDRChannelConfig` - Configuration struct for SDR channels (sample_rate, frequency, gain, bandwidth, antenna)
- `TxStats` - Statistics struct for TX streams (total_samples transmitted)
- `stream_data(dev_args, config, end_condition)` - Stream RX data from SoapySDR devices (returns data and warning channels)
- `stream_data(dev_args, config, input_channel)` - Stream TX data to SoapySDR devices (returns stats and warning channels)
- `sdr_periodogram_liveplot(...)` - Live spectrum analysis with real-time plotting
- `sdr_record_to_file(path, ...)` - One-line SDR recording to files

## API Reference

### Core Types

#### `SignalChannel{T,N}`
A channel that enforces matrix dimensions for type safety in multi-channel signal processing.

**Constructors:**
- `SignalChannel{T,N}(num_samples, [buffer_size=16])` - `N` antenna channels, or one with `SignalChannel{T}`
- `SignalChannel{T,N}(func, num_samples, [buffer_size=16]; spawn=false)` - Also run `func(channel)` in a task and close the channel when it ends

### Channel Utilities

- `consume_channel(f, channel, args...)` - Process all data from a channel until it closes
- `consume_channel_with_warnings(f, channel; max_warnings=20)` - Process data while capturing stderr warnings
- `tee(channel)` - Split a channel into two synchronized outputs
- `rechunk(channel, new_size)` - Convert chunk sizes in a stream
- `write_to_file(channel, filepath)` - Write channel data to files
- `read_from_file(filepath, num_samples, num_channels; T=ComplexF32, reuse_buffers=true)` - Read data from files into a channel
- `read_files(files, num_samples, end_condition=nothing; type=Complex{Int16}, sampling_frequency=nothing, reuse_buffers=true, ...)` - Read one file per antenna channel
- `read_multiband_files(files, num_samples, end_condition=nothing; num_bands, unpack_samples!, reuse_buffers=true, ...)` - Read several frequency bands into one channel each, aligned in time
- `read_uint8_iq_file(file, num_samples, end_condition=nothing; center=128, type=Complex{Int16}, reuse_buffers=true, ...)` - Read interleaved 8-bit offset-binary I/Q samples

### Stream Utilities

- `spawn_signal_channel_thread(f; T, num_samples, num_antenna_channels, buffers_in_flight)` - Run function in separate thread with SignalChannel output
- `membuffer(channel, max_size)` - Add buffering for real-time applications
- `BufferPool(channel)` - Create a pool of reusable buffers for the producer of a channel
- `next_buffer!(pool)` - Get the next buffer to fill from a pool

### Periodogram Analysis

- `PeriodogramData` - Data structure containing frequency bins, power values, and timestamp
- `calculate_periodogram(channel, sampling_freq; window=hamming, push_roughly_every=100u"ms")` - Compute periodograms from signal stream
- `periodogram_liveplot(periodogram_channel)` - Display live periodogram with warning capture

## Use Cases

- **Multi-antenna GNSS receivers**: Process signals from multiple antennas simultaneously
- **Software Defined Radio (SDR)**: Handle real-time SDR data streams with recording and visualization
- **Spectrum analysis**: Real-time periodogram visualization with warning monitoring
- **Signal processing pipelines**: Chain processing stages with type-safe channels
- **File-based signal processing**: Read and write multi-channel signal data
- **Testing and simulation**: Generate synthetic multi-channel signals

## Thread Safety

SignalChannels is built on Julia's thread-safe `Channel` primitive. Its operations are safe for concurrent access from multiple tasks/threads. The buffers themselves are passed by reference: channels whose producer reuses them (see [Reusing Buffers](#reusing-buffers), and the outputs of `rechunk`, `mux`, `add` and `stream_data`) must have a single consumer that is done with a buffer before it takes the next one.

## Performance Considerations

- **Zero-copy views**: Use views when possible to avoid unnecessary allocations
- **Buffer reuse**: Use `BufferPool`, as the file readers do by default, instead of allocating a matrix per chunk
- **Buffer sizing**: Tune `buffers_in_flight` parameter for your workload
- **Rechunking overhead**: Minimize rechunking operations in hot paths
- **Thread spawning**: Use `spawn=true` to distribute work across threads

## Related Packages

- [SoapySDR.jl](https://github.com/JuliaTelecom/SoapySDR.jl) - Julia bindings for SoapySDR
- [DSP.jl](https://github.com/JuliaDSP/DSP.jl) - Digital signal processing in Julia
- [LiveLayoutUnicodePlots.jl](https://github.com/zsoerenm/LiveLayoutUnicodePlots.jl) - Live plotting in the terminal

## License

MIT License

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.
