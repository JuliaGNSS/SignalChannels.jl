using Unitful: @u_str, upreferred, ustrip

"""
    read_files(files, num_samples, end_condition=nothing; type=Complex{Int16},
               unpack_samples! = nothing, sampling_frequency=nothing,
               reuse_buffers=true)

Return a `SignalChannel` that yields `num_samples`-long chunks read from `files`, one
file per antenna channel (a single path is treated as one channel). Samples are read
as `type` elements. An incomplete last chunk is dropped.

The files are read in a spawned task, which closes the channel when it is done. If it fails,
the channel is closed with its error.

# Arguments
- `files`: Path or vector of paths
- `num_samples`: Number of samples per chunk
- `end_condition`: When to stop before the end of the files. An `Integer` is the number of
  samples to read, rounded up to whole chunks. A `Base.Event` stops the read once it is
  notified. `nothing` reads everything. (default: `nothing`)
- `type`: Element type of the chunks (default: `Complex{Int16}`)
- `unpack_samples!`: Function that reads one chunk, for packed or otherwise encoded samples,
  see below. With `nothing`, each file holds the raw samples of one antenna channel, stored as
  `type`. (default: `nothing`)
- `sampling_frequency`: Pass the sampling frequency of the recording, e.g. `5e6u"Hz"`, to
  replay it in real time, see below. With `nothing`, chunks are read as fast as they are
  consumed. (default: `nothing`)
- `reuse_buffers`: Whether to cycle through a fixed set of matrices, see below. **Pass `false`
  if you keep chunks**, e.g. with `collect` or `tee`. (default: `true`)

# Reusing buffers

By default the chunks come from a [`BufferPool`](@ref), so that allocations do not grow with
the length of the recording. **A chunk is overwritten after the next one is taken**, without
any check. The channel must therefore have a single consumer that is done with a chunk before
it takes the next one:

- Safe: a `for` loop that does not store the chunks, `consume_channel`, `write_to_file`, `add`,
  `mux`, and `rechunk` to a different chunk size
- Not safe: `collect`, `tee`, `membuffer`, and anything else that holds on to chunks

For these, pass `reuse_buffers=false`: every chunk is then a new matrix, which the consumer may
keep. See [`BufferPool`](@ref) for the full rules.

# Custom sample formats

`unpack_samples!(streams, chunk)` gets the vector of open files and a matrix of `type` with
`num_samples` rows and one column per file. It

- must fill `chunk` **completely**: the chunk arrives uninitialized or still holding older
  samples. At the end of the data it must throw an `EOFError` instead, as `read!` does. The
  incomplete chunk is then dropped and the channel is closed.
- must not hold on to the chunk after it returns, and owns any temporary buffers it needs.

# Real-time replay

With a `sampling_frequency`, chunks are released on a fixed schedule, one chunk's worth of
signal time (`num_samples / sampling_frequency`) apart. The replay neither runs ahead of the
pace of the recording nor drifts behind it. It is limited by the resolution of `sleep`, about
1 ms: much shorter chunk periods cannot be tracked, and the replay is then slower than real
time.

# Examples
```julia
# Two antenna channels, stored as raw Complex{Int16}
for chunk in read_files(["antenna1.dat", "antenna2.dat"], 4096)
    # `chunk` is a 4096×2 matrix. Be done with it before the next iteration
end

# Keep the chunks
chunks = collect(read_files("antenna1.dat", 4096; reuse_buffers=false))
```
"""
function read_files(
    files,
    num_samples,
    end_condition::Union{Nothing,Integer,Base.Event}=nothing;
    type=Complex{Int16},
    unpack_samples! = nothing,
    sampling_frequency=nothing,
    reuse_buffers::Bool=true,
)
    files isa AbstractVector || (files = [files])
    # The one-band case, except that `unpack_samples!` gets the chunk itself, not a tuple.
    unpack_bands! =
        isnothing(unpack_samples!) ? nothing :
        (streams, (chunk,)) -> unpack_samples!(streams, chunk)
    return only(
        read_multiband_files(
            files,
            num_samples,
            end_condition;
            num_bands=1,
            unpack_samples! = unpack_bands!,
            type,
            num_antenna_channels=length(files),
            sampling_frequency,
            reuse_buffers,
        ),
    )
end

"""
    read_multiband_files(files, num_samples, end_condition=nothing; num_bands=nothing,
                         unpack_samples! = nothing, type=Complex{Int16},
                         num_antenna_channels=1, sampling_frequency=nothing,
                         reuse_buffers=true)

Read a recording of several frequency bands, and return a `Tuple` with one `SignalChannel` per
band. One spawned task reads all bands together: each step puts one chunk of `num_samples`
samples into each channel, so the n-th chunks of all bands cover the same time.

By default `files` holds one file per band, with samples stored as `type`:

```julia
band1, band2 = read_multiband_files(["band1.dat", "band2.dat"], num_samples)
```

With several antennas (`num_antenna_channels`) that is one file per band and antenna: first all
antennas of the first band, then those of the second, and so on. The read ends for all bands
with the shortest file.

# Other formats

Pass `num_bands` and `unpack_samples!` for a recording that interleaves its bands or stores
packed samples. The files (a path or a vector of paths) are opened once and read in a single
pass. `unpack_samples!(streams, chunks)` reads one chunk per band: `streams` is the vector of
open files and `chunks` a tuple with one `num_samples × num_antenna_channels` matrix of `type`
per band. It

- must fill **every** chunk completely: a chunk arrives uninitialized or still holding older
  samples. At the end of the data it must throw an `EOFError` instead, as `read!` does. The
  incomplete chunks are then dropped for all bands and the channels are closed.
- must not hold on to the chunks after it returns, and owns any temporary buffers it needs.

For example, for two bands stored as alternating blocks of `num_samples` samples:

```julia
band1, band2 = read_multiband_files(
    "recording.dat",
    num_samples;
    num_bands=2,
    unpack_samples! = (streams, chunks) ->
        foreach(chunk -> read!(only(streams), chunk), chunks),
)
```

# Reading and consuming

`end_condition`, `sampling_frequency` (real-time replay) and `reuse_buffers` work as for
[`read_files`](@ref). An `Integer` `end_condition` counts the samples of one band. Each channel
has its own buffers: be done with a chunk before you take the next one from the same channel, or
pass `reuse_buffers=false`.

Consume the channels **in lock-step**. They are filled by the same task, so draining one before
the other blocks forever once the other's buffer is full. If the read fails with anything but
an `EOFError`, all channels are closed with that error. Closing one of the channels also ends
the read for the others.
"""
function read_multiband_files(
    files,
    num_samples,
    end_condition::Union{Nothing,Integer,Base.Event}=nothing;
    num_bands::Union{Nothing,Integer}=nothing,
    unpack_samples! = nothing,
    type=Complex{Int16},
    num_antenna_channels::Integer=1,
    sampling_frequency=nothing,
    reuse_buffers::Bool=true,
)
    files isa AbstractVector || (files = [files])
    if isnothing(unpack_samples!)
        isnothing(num_bands) && (num_bands = length(files) ÷ num_antenna_channels)
        length(files) == num_bands * num_antenna_channels || throw(
            ArgumentError(
                "without `unpack_samples!`, one file per band and antenna is needed, but " *
                "there are $(length(files)) files for $num_bands band(s) with " *
                "$num_antenna_channels antenna(s)",
            ),
        )
        unpack_samples! = _read_one_file_per_column!
    elseif isnothing(num_bands)
        throw(ArgumentError("`unpack_samples!` needs `num_bands` as well"))
    end
    num_bands >= 1 ||
        throw(ArgumentError("num_bands must be at least 1, but is $num_bands"))
    chunk_period = _replay_chunk_period(num_samples, sampling_frequency)
    outs = ntuple(
        _ -> SignalChannel{type,num_antenna_channels}(num_samples),
        Int(num_bands),
    )
    task = Threads.@spawn _read_files!(
        unpack_samples!,
        outs,
        files,
        end_condition,
        chunk_period,
        reuse_buffers,
    )
    # Closes every channel when the task ends, with its error if it failed.
    foreach(out -> bind(out, task), outs)
    return outs
end

# The default `unpack_samples!`: one file per band and antenna, all antennas of a band in a row.
_read_one_file_per_column!(streams, chunks) = foreach(
    _read_columns!,
    Iterators.partition(streams, size(first(chunks), 2)),
    chunks,
)

# The task behind all file readers: open `files` and in each step put one chunk into each of the
# channels `outs`, until `end_condition` or the end of the files. `unpack_samples!(streams,
# chunks)` gets a tuple with one chunk per channel and must overwrite all of them. None is put
# before all are filled, so the channels always get the same number of chunks.
#
# With `reuse_buffers` the chunks of each channel come from a pool, which relies on the consumer
# being done with a chunk before it takes the next (see `BufferPool`). Otherwise each chunk is a
# new matrix.
function _read_files!(
    unpack_samples!::F,
    outs::Tuple{Vararg{SignalChannel}},
    files,
    end_condition,
    chunk_period,
    reuse_buffers::Bool,
) where {F}
    streams = open.(files)
    try
        # The loop is compiled for each of the two sources, so that it is type-stable
        sources = reuse_buffers ? map(BufferPool, outs) : outs
        _put_chunks!(unpack_samples!, streams, sources, outs, end_condition, chunk_period)
    catch e
        # The end of the files ends the stream: the channels are closed
        e isa EOFError || rethrow()
    finally
        close.(streams)
    end
end

function _put_chunks!(
    unpack_samples!::F,
    streams,
    sources,
    outs,
    end_condition,
    chunk_period,
) where {F}
    num_samples = first(outs).num_samples
    num_read_samples = 0
    deadline = time()
    while !_is_reached(end_condition, num_read_samples)
        chunks = map(_next_chunk!, sources)
        unpack_samples!(streams, chunks)
        num_read_samples += num_samples
        map(put!, outs, chunks)
        deadline = _pace_replay(deadline, chunk_period)
    end
end

"""
    read_uint8_iq_file(file, num_samples, end_condition=nothing; center=128,
                       type=Complex{Int16}, sampling_frequency=nothing,
                       reuse_buffers=true)

Return a `SignalChannel` that yields `num_samples`-long chunks read from a single raw
recording of interleaved 8-bit **unsigned offset-binary** in-phase/quadrature samples, the
native sample format of many SDRs (e.g. RTL-SDR). Each unsigned byte pair `(I, Q)` is recentred
on `center` (128 for standard offset binary, where 128 ≈ zero) and returned as a baseband
sample of element type `type`. An incomplete last chunk is dropped.

This is the single-file, offset-binary counterpart to [`read_files`](@ref), which reads
samples that are already stored in the target element type. The recentred samples satisfy
`|real|, |imag| ≤ center`. For a float `type` (e.g. `ComplexF32`) use `center=127.5` for exact
midscale recentring. A `center` that `type` cannot represent throws an `InexactError`.

`end_condition`, `sampling_frequency` (real-time replay) and `reuse_buffers` work as for
[`read_files`](@ref). In particular, a chunk is overwritten after the next one is taken: pass
`reuse_buffers=false` to `collect` or `tee` the channel.
"""
function read_uint8_iq_file(
    file,
    num_samples,
    end_condition::Union{Nothing,Integer,Base.Event}=nothing;
    center=128,
    type=Complex{Int16},
    sampling_frequency=nothing,
    reuse_buffers::Bool=true,
)
    # Converted here rather than in the reader task, so that a `center` that `type` cannot
    # represent (127.5 as `Int16`) throws at the caller.
    c = real(type)(center)
    raw = Vector{UInt8}(undef, 2 * num_samples)
    function unpack_uint8_iq!(streams, chunk)
        read!(only(streams), raw)
        _recentre_uint8_iq!(chunk, raw, c)
    end
    return read_files(
        file,
        num_samples,
        end_condition;
        type,
        unpack_samples! = unpack_uint8_iq!,
        sampling_frequency,
        reuse_buffers,
    )
end

# Unpack the interleaved offset-binary bytes `raw`, centred on `c`, into the single-column
# `chunk`.
function _recentre_uint8_iq!(chunk::AbstractMatrix{Complex{T}}, raw, c::T) where {T}
    @inbounds for i in axes(chunk, 1)
        chunk[i, 1] = complex(T(raw[2i-1]) - c, T(raw[2i]) - c)
    end
    return chunk
end

_next_chunk!(pool::BufferPool) = next_buffer!(pool)
_next_chunk!(out::SignalChannel{T,N,M}) where {T,N,M} = M(undef, out.num_samples, N)

_is_reached(::Nothing, num_read_samples) = false
_is_reached(end_condition::Integer, num_read_samples) = num_read_samples >= end_condition
_is_reached(end_condition::Base.Event, num_read_samples) = end_condition.set

# Seconds of signal in one `num_samples` chunk at `sampling_freq`, used to pace real-time
# replay. `nothing` (no sampling frequency) means "no pacing — push as fast as possible".
_replay_chunk_period(_, ::Nothing) = nothing
_replay_chunk_period(num_samples, sampling_freq) =
    ustrip(u"s", upreferred(num_samples / sampling_freq))

# Sleep until the next chunk is due and return the deadline for the chunk after it.
#
# Paced against an absolute schedule rather than `sleep(chunk_period)` per chunk, because a
# per-chunk sleep accumulates two errors monotonically: the blocking `put!` that hands the
# chunk to the consumer is not deducted from the wait, and `sleep` has ~1 ms granularity and
# always overshoots — at a 4 ms chunk that is a 25 % drift *per chunk*. Advancing a deadline
# instead absorbs both, and a chunk that ran late simply gets no sleep (the schedule catches
# up rather than falling further behind).
#
# The floor is `sleep`'s own resolution: chunk periods below ~1 ms cannot be tracked
# chunk-by-chunk at all, and replay then runs slower than real time no matter what.
_pace_replay(deadline, ::Nothing) = deadline
function _pace_replay(deadline, chunk_period)
    deadline += chunk_period
    remaining = deadline - time()
    remaining > 0 && sleep(remaining)
    return deadline
end

# Read each column of `chunk` from its own stream. Throws an `EOFError` if one is short.
_read_columns!(streams, chunk) = foreach(read!, streams, eachcol(chunk))
