module MatrixChannelTest

using Test: @test, @testset, @test_throws
using SignalChannels: SignalChannel, num_antenna_channels, rechunk, membuffer
using FixedSizeArrays: FixedSizeMatrixDefault

@testset "SignalChannel" begin
    @testset "Construction" begin
        chan = SignalChannel{ComplexF32,4}(1024)
        @test chan.num_samples == 1024
        @test num_antenna_channels(chan) == 4
        @test isopen(chan)
    end

    @testset "Construction with buffer size" begin
        chan = SignalChannel{ComplexF32,2}(512, 10)
        @test chan.num_samples == 512
        @test num_antenna_channels(chan) == 2
        @test isopen(chan)
    end

    @testset "Is an AbstractChannel of its elements" begin
        M = FixedSizeMatrixDefault{ComplexF32}
        for (chan, element_type) in (
            SignalChannel{ComplexF32}(8) => Matrix{ComplexF32},
            SignalChannel{ComplexF32,2}(8) => Matrix{ComplexF32},
            SignalChannel{ComplexF32,2,M}(8) => M,
        )
            @test chan isa AbstractChannel{element_type}
            @test !(chan isa AbstractChannel{ComplexF32})
            @test eltype(chan) == eltype(typeof(chan)) == element_type
            # The element type that generic code sees, like for a Channel
            element_type_of(::AbstractChannel{E}) where {E} = E
            @test element_type_of(chan) == eltype(chan)
            @test chan isa AbstractChannel{<:AbstractMatrix{ComplexF32}}
        end
    end

    @testset "Put and take with correct dimensions" begin
        chan = SignalChannel{ComplexF32,4}(1024)
        data = Matrix{ComplexF32}(rand(ComplexF32, 1024, 4))

        @async put!(chan, data)
        received = take!(chan)

        @test size(received) == (1024, 4)
        @test received == data
    end

    @testset "Put with incorrect dimensions throws error" begin
        chan = SignalChannel{ComplexF32,4}(1024)
        wrong_data = Matrix{ComplexF32}(rand(ComplexF32, 512, 4))  # Wrong number of samples

        @test_throws ArgumentError put!(chan, wrong_data)

        wrong_data2 = Matrix{ComplexF32}(rand(ComplexF32, 1024, 2))  # Wrong number of channels
        @test_throws ArgumentError put!(chan, wrong_data2)
    end

    @testset "Channel state operations" begin
        chan = SignalChannel{ComplexF32,4}(1024, 1)  # Buffer size of 1
        @test isopen(chan)
        @test isempty(chan)
        @test !isready(chan)

        data = Matrix{ComplexF32}(rand(ComplexF32, 1024, 4))
        put!(chan, data)

        @test isready(chan)
        @test !isempty(chan)

        close(chan)
        @test !isopen(chan)
    end

    @testset "Construction with function" begin
        chan = SignalChannel{ComplexF32,4}(1024, 5) do c
            for i in 1:3
                data = Matrix{ComplexF32}(fill(ComplexF32(i, 0), 1024, 4))
                put!(c, data)
            end
        end

        result1 = take!(chan)
        @test all(result1 .== ComplexF32(1, 0))

        result2 = take!(chan)
        @test all(result2 .== ComplexF32(2, 0))

        result3 = take!(chan)
        @test all(result3 .== ComplexF32(3, 0))
    end

    @testset "Iteration" begin
        chan = SignalChannel{ComplexF32,4}(1024, 5) do c
            for i in 1:3
                data = Matrix{ComplexF32}(fill(ComplexF32(i, 0), 1024, 4))
                put!(c, data)
            end
        end

        count = 0
        for data in chan
            count += 1
            @test size(data) == (1024, 4)
        end
        @test count == 3
    end

    @testset "Multiple put/take operations" begin
        chan = SignalChannel{Float64,2}(100, 3)

        task = @async begin
            for i in 1:5
                data = Matrix{Float64}(fill(Float64(i), 100, 2))
                put!(chan, data)
            end
            close(chan)
        end

        results = []
        for data in chan
            push!(results, data[1, 1])
        end

        @test results == [1.0, 2.0, 3.0, 4.0, 5.0]
        wait(task)
    end

    @testset "eltype" begin
        chan_f32 = SignalChannel{ComplexF32,4}(1024)
        @test eltype(chan_f32) == Matrix{ComplexF32}

        chan_f64 = SignalChannel{Float64,2}(512)
        @test eltype(chan_f64) == Matrix{Float64}

        # Test single channel
        chan_single = SignalChannel{ComplexF32}(1024)
        @test eltype(chan_single) == Matrix{ComplexF32}
    end

    @testset "Single channel with matrices" begin
        chan = SignalChannel{ComplexF32}(1024)
        @test chan.num_samples == 1024
        @test num_antenna_channels(chan) == 1
        @test isopen(chan)

        # Put and take matrix with shape (1024, 1)
        data = Matrix{ComplexF32}(rand(ComplexF32, 1024, 1))
        @async put!(chan, data)
        received = take!(chan)

        @test received isa Matrix{ComplexF32}
        @test size(received) == (1024, 1)
        @test received == data
    end

    @testset "Single channel with function constructor" begin
        chan = SignalChannel{ComplexF32}(1024) do c
            for i in 1:3
                data = Matrix{ComplexF32}(fill(ComplexF32(i, 0), 1024, 1))
                put!(c, data)
            end
        end

        result1 = take!(chan)
        @test result1 isa Matrix{ComplexF32}
        @test size(result1) == (1024, 1)
        @test all(result1 .== ComplexF32(1, 0))

        result2 = take!(chan)
        @test all(result2 .== ComplexF32(2, 0))

        result3 = take!(chan)
        @test all(result3 .== ComplexF32(3, 0))
    end

    @testset "similar" begin
        # Test SignalChannel similar
        input = SignalChannel{ComplexF32,4}(1024, 10)

        # Default: buffer size 16
        output1 = similar(input)
        @test output1 isa SignalChannel{ComplexF32,4}
        @test output1.num_samples == 1024
        @test num_antenna_channels(output1) == 4

        # With buffer size
        output2 = similar(input, 32)
        @test output2 isa SignalChannel{ComplexF32,4}
        @test output2.num_samples == 1024
        @test num_antenna_channels(output2) == 4

        # Test generic Channel similar
        input_chan = Channel{Int}(10)
        output_chan1 = similar(input_chan)
        @test output_chan1 isa Channel{Int}

        output_chan2 = similar(input_chan, 20)
        @test output_chan2 isa Channel{Int}
    end

    chunk(i) = fill(ComplexF32(i), 8, 2)

    @testset "size 0 is unbuffered" begin
        chan = SignalChannel{ComplexF32,2}(8, 0)
        done = Threads.Atomic{Bool}(false)
        producer = Threads.@spawn begin
            put!(chan, chunk(1))
            done[] = true
            put!(chan, [chunk(2), chunk(3)])
            close(chan)
        end
        sleep(0.1)
        @test !done[]  # blocks without a consumer
        @test [data[1] for data in chan] == [1, 2, 3]
        wait(producer)

        # Through the transforms
        src = SignalChannel{ComplexF32,2}(8, 0; spawn=true) do c
            foreach(i -> put!(c, chunk(i)), 1:20)
        end
        out = membuffer(rechunk(rechunk(src, 4, 0), 16, 0), 0)
        @test [data[1] for data in out] == 1:2:19

        @test_throws ArgumentError SignalChannel{ComplexF32,2}(8, -1)
    end

    @testset "batch put! and take!" begin
        # More items than fit into the channel
        chan = SignalChannel{ComplexF32,2}(8, 2)
        buffers = [chunk(i) for i in 1:10]
        producer = Threads.@spawn put!(chan, buffers)
        first_ones = take!(chan, 4)
        @test first_ones isa Vector{Matrix{ComplexF32}}
        @test all(first_ones .=== buffers[1:4])
        output = Vector{Matrix{ComplexF32}}(undef, 6)
        @test take!(chan, output) == 6
        @test all(output .=== buffers[5:10])
        @test fetch(producer) === buffers

        @test take!(chan, 0) == Matrix{ComplexF32}[]
        @test take!(chan, -1) == Matrix{ComplexF32}[]
        @test take!(chan, Matrix{ComplexF32}[]) == 0

        # Nothing is put if one of the matrices does not fit
        @test_throws ArgumentError put!(chan, [chunk(1), zeros(ComplexF32, 7, 2)])
        @test isempty(chan)

        # Closed before all items are there
        put!(chan, chunk(1))
        close(chan)
        @test_throws InvalidStateException take!(chan, 2)
        @test_throws InvalidStateException put!(chan, buffers)
    end

    @testset "closing" begin
        chan = SignalChannel{ComplexF32,2}(8, 4)
        put!(chan, chunk(1))
        put!(chan, chunk(2))
        close(chan)
        @test_throws InvalidStateException put!(chan, chunk(3))
        @test take!(chan)[1] == 1  # queued items are still delivered
        @test [data[1] for data in chan] == [2]
        @test_throws InvalidStateException take!(chan)
        @test_throws InvalidStateException wait(chan)

        # Wakes up a blocked producer and a blocked consumer
        full = SignalChannel{ComplexF32,2}(8, 1)
        put!(full, chunk(1))
        producer = Threads.@spawn put!(full, chunk(2))
        empty_chan = SignalChannel{ComplexF32,2}(8, 1)
        consumer = Threads.@spawn take!(empty_chan)
        sleep(0.1)
        close(full)
        close(empty_chan)
        for task in (producer, consumer)
            wait(task; throw=false)
            @test task.exception isa InvalidStateException
        end

        # With an explicit exception
        chan = SignalChannel{ComplexF32,2}(8, 4)
        put!(chan, chunk(1))
        close(chan, ErrorException("boom"))
        @test take!(chan)[1] == 1
        @test_throws ErrorException("boom") take!(chan)
        @test_throws ErrorException("boom") put!(chan, chunk(1))
        @test_throws ErrorException("boom") collect(chan)
    end

    @testset "bind" begin
        # Failing producer: queued items first, then its error
        chan = SignalChannel{ComplexF32,2}(8, 4; spawn=true) do c
            put!(c, chunk(1))
            error("boom")
        end
        received = ComplexF32[]
        err = try
            for data in chan
                push!(received, data[1])
            end
        catch e
            e
        end
        @test received == [1]
        @test err isa TaskFailedException
        @test err.task.exception == ErrorException("boom")
        @test_throws TaskFailedException take!(chan)
        @test_throws TaskFailedException take!(chan, 1)
        @test_throws TaskFailedException put!(chan, chunk(1))

        # Failing consumer: its error reaches the blocked producer
        chan = SignalChannel{ComplexF32,2}(8, 1)
        consumer = Threads.@spawn begin
            take!(chan)
            error("boom")
        end
        bind(chan, consumer)
        @test_throws TaskFailedException foreach(i -> put!(chan, chunk(i)), 1:10)

        # A task that fails after it closed the channel
        chan = SignalChannel{ComplexF32,2}(8, 4)
        task = Threads.@spawn begin
            put!(chan, chunk(1))
            close(chan)
            error("boom")
        end
        wait(task; throw=false)
        bind(chan, task)
        sleep(0.1)
        @test take!(chan)[1] == 1
        @test_throws TaskFailedException take!(chan)

        # A task that ends normally closes the channel
        chan = SignalChannel{ComplexF32,2}(8, 4)
        bind(chan, Threads.@spawn nothing)
        @test isempty(collect(chan))
        @test !isopen(chan)
    end

    @testset "hot loops do not allocate" begin
        function put_take!(chan, buffer, n)
            for _ in 1:n
                put!(chan, buffer)
                take!(chan)
            end
        end
        function batch!(chan, buffers, output, n)
            for _ in 1:n
                put!(chan, buffers)
                take!(chan, output)
            end
        end
        function iterate!(chan)
            count = 0
            for _ in chan
                count += 1
            end
            return count
        end
        function fill_and_close!(chan, buffer, n)
            foreach(_ -> put!(chan, buffer), 1:n)
            close(chan)
            return chan
        end

        chan = SignalChannel{ComplexF32,2}(8, 16)
        buffers = [chunk(i) for i in 1:4]
        output = similar(buffers)
        put_take!(chan, buffers[1], 1000)
        batch!(chan, buffers, output, 1000)
        @test @allocated(put_take!(chan, buffers[1], 1000)) == 0
        @test @allocated(batch!(chan, buffers, output, 1000)) == 0

        # Ending the iteration throws and catches internally, which allocates a bit once
        new_chan(n) = fill_and_close!(SignalChannel{ComplexF32,2}(8, n), buffers[1], n)
        iterate!(new_chan(10))
        few, many = new_chan(10), new_chan(10_000)
        allocated_few = @allocated iterate!(few)
        allocated_many = @allocated iterate!(many)
        @test abs(allocated_many - allocated_few) < 10_000
    end
end

end # module MatrixChannelTest
