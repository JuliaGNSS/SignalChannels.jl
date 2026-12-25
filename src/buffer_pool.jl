"""
    BufferPool{M}

Fixed set of buffers that a producer cycles through. Create one with
[`buffer_pool`](@ref) and get buffers from it with [`next_buffer!`](@ref).
"""
mutable struct BufferPool{M<:AbstractMatrix}
    const buffers::Vector{M}
    next_idx::Int
end

"""
    buffer_pool(channel::SignalChannel) -> BufferPool

Create a pool of reusable, uninitialized buffers for the producer of `channel`, so that
it does not have to allocate a new matrix per chunk. The buffers have the dimensions and
the backing type of `channel`. Get them one after the other with [`next_buffer!`](@ref).

The pool holds the channel's capacity + 3 buffers: those queued in the channel, one at
the consumer, one being filled and one spare.

# When it is safe

Buffers are passed by reference and are overwritten later, without any check. Therefore:

- The channel must have a single consumer, and it must be done with a buffer **before it
  takes the next one**. Whatever it needs for longer, it must copy.
- The producer must `put!` each buffer into `channel` before it asks for the next one.
  If there is nothing to put (e.g. a read timed out), refill the buffer it already has.
- One pool serves one producer and one channel.

Iterating with `for`, `consume_channel`, `write_to_file`, `calculate_periodogram`,
`rechunk` to a different chunk size, `mux` and `add` are safe consumers: they use or copy
a buffer before they take the next one. (`rechunk` to the *same* chunk size returns its
input channel, so the rules above apply to whoever consumes that.)

Do **not** use a pool if the consumer holds on to buffers. These would see them
overwritten:

- `collect(channel)` and anything else that stores the buffers
- `tee` and `membuffer`, which queue the same buffers again in their output channels
- `take!(channel, n)` and `take!(channel, output)`, which hold several buffers at once.
  This includes transmitting with `stream_data` when the chunks are smaller than the
  device's MTU.

# Examples
```julia
chan = SignalChannel{ComplexF32,4}(1024; spawn=true) do out
    pool = buffer_pool(out)
    for i in 1:100
        buffer = next_buffer!(pool)
        fill!(buffer, i)  # overwrite the whole buffer, it holds old data
        put!(out, buffer)
    end
end

for buffer in chan
    println(sum(buffer))  # done with `buffer` before the next one is taken
end
```
"""
function buffer_pool(channel::SignalChannel{T,N,M}) where {T,N,M}
    num_buffers = _capacity(channel) + 3
    return BufferPool{M}([M(undef, channel.num_samples, N) for _ in 1:num_buffers], 1)
end

"""
    next_buffer!(pool::BufferPool)

Return the next buffer to fill. It still holds the data of an earlier chunk (or is
uninitialized), so overwrite all of it. Does not allocate.

See [`buffer_pool`](@ref) for the rules producer and consumer must follow.
"""
function next_buffer!(pool::BufferPool)
    buffer = pool.buffers[pool.next_idx]
    pool.next_idx = mod1(pool.next_idx + 1, length(pool.buffers))
    return buffer
end
