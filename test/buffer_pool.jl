module BufferPoolTest

using Test: @test, @testset
using SignalChannels:
    SignalChannel, buffer_pool, next_buffer!, rechunk, add, read_from_file, consume_channel
using FixedSizeArrays: FixedSizeMatrixDefault

# Fills each buffer with its chunk number, as fast as the channel takes them
function pooled_source(num_samples, capacity, num_chunks)
    SignalChannel{ComplexF32,2}(num_samples, capacity; spawn=true) do out
        pool = buffer_pool(out)
        for i in 1:num_chunks
            buffer = next_buffer!(pool)
            fill!(buffer, i)
            put!(out, buffer)
        end
    end
end

# Writes `num_chunks` chunks per antenna channel, all samples distinct
function write_test_files(path, num_samples, num_chunks; extra_samples=0)
    total = num_samples * num_chunks + extra_samples
    data = [ComplexF32(i, antenna) for i in 1:total, antenna in 1:2]
    for antenna in 1:2
        write("$(path)ComplexF32$antenna.dat", data[:, antenna])
    end
    return data
end

@testset "Buffer pool" begin
    @testset "buffers" begin
        for capacity in (0, 1, 16)
            chan = SignalChannel{ComplexF32,4}(32, capacity)
            pool = buffer_pool(chan)
            num_buffers = capacity + 3
            buffers = [next_buffer!(pool) for _ in 1:num_buffers]
            @test eltype(buffers) == Matrix{ComplexF32}
            @test all(==((32, 4)) ∘ size, buffers)
            @test allunique(pointer.(buffers))
            # Starts over in the same order
            @test all(next_buffer!(pool) === buffer for buffer in buffers)
        end

        M = FixedSizeMatrixDefault{Float64}
        @test next_buffer!(buffer_pool(SignalChannel{Float64,2,M}(32))) isa M
    end

    @testset "next_buffer! does not allocate" begin
        pool = buffer_pool(SignalChannel{ComplexF32,4}(32))
        cycle!(pool) = foreach(_ -> next_buffer!(pool), 1:100)
        cycle!(pool)
        @test @allocated(cycle!(pool)) == 0
    end

    @testset "slow consumer never sees its buffer change (capacity $capacity)" for capacity in (0, 1, 2, 16)
        num_chunks = 60
        intact = true
        received = Int[]
        for buffer in pooled_source(64, capacity, num_chunks)
            push!(received, real(buffer[1]))
            # Let the producer run until it blocks, then look again
            for _ in 1:3
                sleep(0.001)
                intact &= all(==(received[end]), buffer)
            end
        end
        @test intact
        @test received == 1:num_chunks
    end

    @testset "rechunk and add are safe consumers" begin
        num_chunks = 60
        out = rechunk(add(pooled_source(64, 2, num_chunks), pooled_source(64, 2, num_chunks)), 32, 2)
        intact = true
        received = Int[]
        for buffer in out
            sleep(0.001)
            push!(received, real(buffer[1]))
            intact &= all(==(received[end]), buffer)
        end
        @test intact
        @test received == repeat(2:2:2num_chunks; inner=2)
    end

    @testset "read_from_file" begin
        mktempdir() do dir
            path = joinpath(dir, "data")
            num_samples, num_chunks = 100, 50
            # The incomplete last chunk is dropped
            data = write_test_files(path, num_samples, num_chunks; extra_samples=30)
            for reuse_buffers in (false, true)
                chunks = Matrix{ComplexF32}[]
                consume_channel(read_from_file(path, num_samples, 2; reuse_buffers)) do chunk
                    push!(chunks, copy(chunk))
                end
                @test length(chunks) == num_chunks
                @test reduce(vcat, chunks) == data[1:num_samples*num_chunks, :]
            end

            # By default, chunks may be kept
            @test allunique(pointer.(collect(read_from_file(path, num_samples, 2))))
            # A file that is shorter than one chunk
            @test isempty(collect(read_from_file(path, 10_000, 2; reuse_buffers=true)))
        end
    end

    @testset "allocations do not grow with the number of chunks" begin
        mktempdir() do dir
            num_samples = 1000
            chunk_bytes = num_samples * 2 * sizeof(ComplexF32)
            few, many = joinpath(dir, "few"), joinpath(dir, "many")
            write_test_files(few, num_samples, 50)
            write_test_files(many, num_samples, 1050)

            # Separate function, as the channel's type is not inferred: the loop over it
            # would allocate in the consumer
            function count_samples(chan::SignalChannel)
                total = 0
                for chunk in chan
                    total += size(chunk, 1)
                end
                return total
            end
            count_samples(path; kwargs...) =
                count_samples(read_from_file(path, num_samples, 2; kwargs...))
            # Counts the allocations of all tasks. Minimum, as others may allocate as well
            allocated(path; kwargs...) =
                minimum(@allocated(count_samples(path; kwargs...)) for _ in 1:5)

            @test count_samples(many; reuse_buffers=true) == 1050 * num_samples
            count_samples(many)
            growth(; kwargs...) = allocated(many; kwargs...) - allocated(few; kwargs...)
            @test growth(; reuse_buffers=true) < 10_000  # for 1000 more chunks
            # Make sure that the measurement sees the reading task's allocations
            @test growth(; reuse_buffers=false) > 900 * chunk_bytes
        end
    end
end

end # module BufferPoolTest
