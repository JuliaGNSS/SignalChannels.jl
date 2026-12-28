module ReadFilesTest

using Test: @test, @testset, @test_throws
using SignalChannels:
    SignalChannel, read_files, read_from_file, read_multiband_files, read_uint8_iq_file
using Unitful: @u_str

# The chunks of `channel`, copied as they arrive, for readers that reuse them
copied_chunks(channel) = [copy(chunk) for chunk in channel]

# The chunks of `channels`, one tuple per step, taken in lock-step and copied as they arrive
copied_chunk_tuples(channels) = [map(copy, chunks) for chunks in zip(channels...)]

# Look at each chunk again after the reader had time to run ahead until it blocks. Returns
# whether they all stayed as they were, and how many there were.
function chunks_stay_intact(channel)
    intact = true
    num_chunks = 0
    for chunk in channel
        before = copy(chunk)
        sleep(0.002)
        intact &= chunk == before
        num_chunks += 1
    end
    return intact, num_chunks
end

# Functions of their own, so that the loop is compiled for the type of the channel and does
# not allocate itself
function count_chunks(channel::SignalChannel)
    num_chunks = 0
    for _ in channel
        num_chunks += 1
    end
    return num_chunks
end
function count_chunks(channels::NTuple{2,SignalChannel})
    num_chunks = 0
    for _ in first(channels)
        take!(last(channels))
        num_chunks += 1
    end
    return num_chunks
end

# Whether `channel` gets closed. Polled, as closing happens in a task of its own.
is_closed_soon(channel) = timedwait(() -> !isopen(channel), 10.0) == :ok

# A test format for several bands. It holds one byte per sampling instant and antenna, antennas
# interleaved, with one real 2-bit sample per band: the sign at bit `2band - 1`, the magnitude
# below it.
decode_2bit(byte, band) =
    complex(Int16((isodd(byte >> (2band - 2)) ? 3 : 1) * (isodd(byte >> (2band - 1)) ? 1 : -1)))

function unpack_band!(chunk, bytes, band)
    num_ants = size(chunk, 2)
    for i in axes(chunk, 1), antenna in 1:num_ants
        chunk[i, antenna] = decode_2bit(bytes[(i-1)*num_ants+antenna], band)
    end
end

function multiband_unpacker()
    bytes = UInt8[]
    function (streams, chunks)
        resize!(bytes, length(first(chunks)))
        read!(only(streams), bytes)
        foreach((chunk, band) -> unpack_band!(chunk, bytes, band), chunks, eachindex(chunks))
    end
end

function single_band_parser(band)
    bytes = UInt8[]
    function (streams, chunk)
        resize!(bytes, length(chunk))
        read!(only(streams), bytes)
        unpack_band!(chunk, bytes, band)
    end
end

@testset "File readers" begin
    @testset "read_uint8_iq_file" begin
        mktempdir() do dir
            # 24 samples of interleaved 8-bit offset-binary I/Q = 48 bytes
            file = joinpath(dir, "iq.uint8")
            write(file, UInt8[UInt8(i % 256) for i in 0:47])

            @testset "Complex{Int16} (default)" begin
                chunks = collect(read_uint8_iq_file(file, 4; reuse_buffers=false))   # 4 samples/chunk -> 6 chunks
                @test length(chunks) == 6
                @test eltype(chunks[1]) == Complex{Int16}
                @test size(chunks[1]) == (4, 1)
                # First (I, Q) byte pair is (0, 1), recentred on 128
                @test chunks[1][1, 1] == complex(Int16(-128), Int16(-127))
            end

            @testset "Integer end_condition" begin
                # Rounded up to whole chunks
                @test count_chunks(read_uint8_iq_file(file, 4, 8)) == 2
                @test count_chunks(read_uint8_iq_file(file, 4, 9)) == 3
            end

            @testset "Float element type with midscale center" begin
                chunks = collect(
                    read_uint8_iq_file(
                        file, 4; center=127.5, type=ComplexF32, reuse_buffers=false),
                )
                @test eltype(chunks[1]) == ComplexF32
                @test chunks[1][1, 1] == ComplexF32(-127.5, -126.5)
            end

            @testset "Rejects a center the element type cannot represent" begin
                # At the call, not in the reader task
                @test_throws InexactError read_uint8_iq_file(file, 4; center=127.5)
            end

            @testset "Real-time replay pacing" begin
                # 6 chunks of 4 samples at 1 kHz ⇒ 4 ms/chunk ⇒ ≳ 24 ms of sleeps; loose lower
                # bound avoids CI-timing flakiness while still proving pacing happens. Same data.
                t = @elapsed chunks =
                    copied_chunks(read_uint8_iq_file(file, 4; sampling_frequency=1000u"Hz"))
                @test length(chunks) == 6
                @test chunks[1][1, 1] == complex(Int16(-128), Int16(-127))
                @test t >= 0.012
            end
        end
    end

    @testset "read_files" begin
        mktempdir() do dir
            # 24 samples, one antenna channel, written as raw little-endian I/Q
            file = joinpath(dir, "iq16.dat")
            write(file, [complex(Int16(i), Int16(-i)) for i in 1:24])

            @testset "Chunked read" begin
                chunks = collect(read_files(file, 4; reuse_buffers=false))   # 4 samples/chunk -> 6 chunks
                @test length(chunks) == 6
                @test eltype(chunks[1]) == Complex{Int16}
                @test size(chunks[1]) == (4, 1)
                @test chunks[1][1, 1] == complex(Int16(1), Int16(-1))
            end

            @testset "Real-time replay pacing" begin
                # 6 chunks of 4 samples at 1 kHz ⇒ 4 ms/chunk ⇒ ≳ 24 ms of pacing
                t = @elapsed chunks = 
                    copied_chunks(read_files(file, 4; sampling_frequency=1000u"Hz"))
                @test length(chunks) == 6
                @test chunks[1][1, 1] == complex(Int16(1), Int16(-1))
                @test t >= 0.012
            end

            @testset "A missing file closes the channel with an error" begin
                @test_throws TaskFailedException collect(read_files(joinpath(dir, "none"), 4))
            end
        end
    end

    @testset "New or reused chunks" begin
        num_samples = 100
        # More chunks than the channel and the pool hold together, plus an incomplete one
        num_chunks = 60
        num_total = num_samples * num_chunks + 30

        mktempdir() do dir
            samples = rand(Complex{Int16}, num_total, 2)
            files = map(1:2) do antenna
                file = joinpath(dir, "Complex{Int16}$antenna.dat")
                write(file, samples[:, antenna])
                file
            end
            uint8_file = joinpath(dir, "iq.uint8")
            uint8_iq = rand(UInt8, 2, num_total)
            write(uint8_file, uint8_iq)
            uint8_samples = [
                complex(Int16(i) - Int16(128), Int16(q) - Int16(128)) for
                (i, q) in eachcol(uint8_iq)
            ]
            # A custom parser: only the first file, conjugated
            function read_conj!(streams, chunk)
                read!(first(streams), chunk)
                chunk .= conj.(chunk)
            end

            # How to read, and the samples to expect
            readers = [
                "read_files" => ((; kw...) -> read_files(files[1], num_samples; kw...), samples[:, 1:1]),
                "read_files, 2 antennas" => ((; kw...) -> read_files(files, num_samples; kw...), samples),
                "read_files, custom parser" => (
                    (; kw...) ->
                        read_files(files[1], num_samples; unpack_samples! = read_conj!, kw...),
                    conj.(samples[:, 1:1]),
                ),
                "read_uint8_iq_file" => (
                    (; kw...) -> read_uint8_iq_file(uint8_file, num_samples; kw...),
                    reshape(uint8_samples, :, 1),
                ),
                "read_multiband_files, first band" => (
                    (; kw...) -> only(read_multiband_files(files[1], num_samples; kw...)),
                    samples[:, 1:1],
                ),
                "read_from_file" => (
                    (; kw...) ->
                        read_from_file(joinpath(dir, ""), num_samples, 2; T=Complex{Int16}, kw...),
                    samples,
                ),
            ]

            @testset "$name" for (name, (read, expected)) in readers
                # The incomplete last chunk is dropped
                expected_chunks =
                    [expected[(i-1)*num_samples .+ (1:num_samples), :] for i in 1:num_chunks]

                # By default buffers are reused: a chunk is intact until the next one is taken
                @test copied_chunks(read()) == expected_chunks
                @test chunks_stay_intact(read()) == (true, num_chunks)
                # The matrices come around again
                @test length(unique(pointer.(collect(read())))) < num_chunks
                @test copied_chunks(read(; reuse_buffers=true)) == expected_chunks

                # Without reuse every chunk is a matrix of its own
                chunks = collect(read(; reuse_buffers=false))
                @test chunks == expected_chunks
                @test allunique(pointer.(chunks))
            end

            @testset "Integer end_condition" begin
                for reuse_buffers in (false, true)
                    channel = read_files(files, num_samples, 2 * num_samples; reuse_buffers)
                    @test count_chunks(channel) == 2
                end
            end
        end
    end

    @testset "read_multiband_files" begin
        num_samples = 100
        num_chunks = 60   # more than channel and pool hold
        mktempdir() do dir
            # Ends in the middle of a chunk
            file = joinpath(dir, "packed.bin")
            bytes = rand(UInt8, num_samples * num_chunks + 30)
            write(file, bytes)
            read_bands(args...; num_bands=3, kwargs...) = read_multiband_files(
                file,
                num_samples,
                args...;
                num_bands,
                unpack_samples! = multiband_unpacker(),
                kwargs...,
            )

            @testset "Same as one read_files per band (reuse_buffers = $reuse_buffers)" for reuse_buffers in
                                                                                           (false, true)
                channels = read_bands(; reuse_buffers)
                @test channels isa NTuple{3,SignalChannel{Complex{Int16},1}}
                # Without reuse, the chunks may be kept
                chunk_tuples =
                    reuse_buffers ? copied_chunk_tuples(channels) : collect(zip(channels...))
                # The incomplete last chunk is dropped for every band
                @test length(chunk_tuples) == num_chunks
                @test all(is_closed_soon, channels)
                for band in 1:3
                    unpack_samples! = single_band_parser(band)
                    @test getindex.(chunk_tuples, band) ==
                          copied_chunks(read_files(file, num_samples; unpack_samples!))
                end
                @test allunique(pointer(chunk) for chunks in chunk_tuples for chunk in chunks)
            end

            @testset "Several antennas and another element type" begin
                channels = read_bands(;
                    num_bands=2, num_antenna_channels=2, type=ComplexF32, reuse_buffers=false)
                @test channels isa NTuple{2,SignalChannel{ComplexF32,2}}
                chunk_tuples = collect(zip(channels...))
                @test length(chunk_tuples) == num_chunks ÷ 2
                for band in 1:2
                    samples = reduce(vcat, getindex.(chunk_tuples, band))
                    full_bytes = reshape(bytes[1:(2*size(samples, 1))], 2, :)
                    @test samples == permutedims(decode_2bit.(full_bytes, band))
                end
            end

            @testset "One file per band and antenna" begin
                # The last file is shorter and ends within its fifth chunk
                files = map(1:6) do i
                    path = joinpath(dir, "file$i.dat")
                    len = i == 6 ? 4 * num_samples + 30 : 5 * num_samples
                    write(path, rand(Complex{Int16}, len))
                    path
                end
                for num_antenna_channels in (1, 2, 3)
                    channels = read_multiband_files(
                        files, num_samples; num_antenna_channels, reuse_buffers=false)
                    @test channels isa NTuple{
                        6 ÷ num_antenna_channels,
                        SignalChannel{Complex{Int16},num_antenna_channels},
                    }
                    chunk_tuples = collect(zip(channels...))
                    # Ends for all bands with the shortest file
                    @test length(chunk_tuples) == 4
                    for (band, band_files) in
                        enumerate(Iterators.partition(files, num_antenna_channels))
                        chunks = copied_chunks(read_files(band_files, num_samples))
                        @test getindex.(chunk_tuples, band) == chunks[1:4]
                    end
                end
                @test only(read_multiband_files(files[1], num_samples)) isa
                      SignalChannel{Complex{Int16},1}
                # The files do not match the bands and antennas
                @test_throws ArgumentError read_multiband_files(files, num_samples; num_bands=2)
                @test_throws ArgumentError read_multiband_files(
                    files,
                    num_samples;
                    num_antenna_channels=4,
                )
                @test_throws ArgumentError read_multiband_files(String[], num_samples)
            end

            @testset "A slow consumer never sees its chunks change" begin
                intact = true
                for chunks in zip(read_bands()...)
                    before = map(copy, chunks)
                    sleep(0.002)
                    intact &= chunks == before
                end
                @test intact
            end

            @testset "end_condition" begin
                # An `Integer` counts the samples of one band, as for `read_files`
                for (end_condition, expected) in
                    (0 => 0, 1 => 1, 2 * num_samples => 2, 2 * num_samples + 1 => 3)
                    chunks = collect(
                        read_files(
                            file,
                            num_samples,
                            end_condition;
                            unpack_samples! = single_band_parser(1),
                        ),
                    )
                    @test length(chunks) == expected
                    @test length(collect(zip(read_bands(end_condition)...))) == expected
                end

                already_set = Base.Event()
                notify(already_set)
                @test isempty(collect(zip(read_bands(already_set)...)))

                event = Base.Event()
                channels = read_bands(event)
                foreach(take!, channels)
                notify(event)
                # Stops short of the end of the file, after the same chunk in every band
                chunk_tuples = collect(zip(channels...))
                @test length(chunk_tuples) < num_chunks - 1
                @test all(is_closed_soon, channels)
                @test all(isempty, channels)
            end

            @testset "Real-time replay pacing" begin
                # 10 chunks per band of 100 samples at 25 kHz ⇒ 4 ms per tuple of chunks, not
                # per chunk
                channels = read_bands(10 * num_samples; sampling_frequency=25_000u"Hz")
                t = @elapsed chunk_tuples = collect(zip(channels...))
                @test length(chunk_tuples) == 10
                @test t >= 0.02
            end

            @testset "An error closes every channel" begin
                num_calls = 0
                unpack! = multiband_unpacker()
                channels = read_multiband_files(
                    file,
                    num_samples;
                    num_bands=2,
                    unpack_samples! = (streams, chunks) -> begin
                        (num_calls += 1) > 3 && error("broken chunk")
                        unpack!(streams, chunks)
                    end,
                )
                @test all(is_closed_soon, channels)
                for channel in channels
                    # The complete chunks still arrive, then the error
                    foreach(_ -> take!(channel), 1:3)
                    @test_throws "broken chunk" take!(channel)
                end
            end

            @testset "Closing one channel ends the read for all" begin
                channels = read_bands()
                close(first(channels))
                @test all(is_closed_soon, channels)
            end

            @test_throws ArgumentError read_bands(; num_bands=0)
            @test_throws ArgumentError read_bands(; num_bands=nothing)
        end
    end

    @testset "Reused chunks: allocations do not grow with the number of chunks" begin
        num_samples = 1000
        few, many = 50, 1050
        mktempdir() do dir
            for n in (few, many)
                write(joinpath(dir, "packed$n"), zeros(UInt8, n * num_samples))
                write(joinpath(dir, "iq8_$n"), zeros(UInt8, 2n * num_samples))
                write(joinpath(dir, "iq16_$n"), zeros(Complex{Int16}, n * num_samples))
                for antenna in 1:2
                    write(joinpath(dir, "from_$(n)_ComplexF32$antenna.dat"), zeros(ComplexF32, n * num_samples))
                end
            end
            path(name, n) = joinpath(dir, "$name$n")
            readers = [
                "read_files" => (n; kw...) -> read_files(path("iq16_", n), num_samples; kw...),
                "read_files, 4 antennas" =>
                    (n; kw...) -> read_files(fill(path("iq16_", n), 4), num_samples; kw...),
                "read_uint8_iq_file" =>
                    (n; kw...) -> read_uint8_iq_file(path("iq8_", n), num_samples; kw...),
                "read_from_file" =>
                    (n; kw...) -> read_from_file(path("from_", n) * "_", num_samples, 2; kw...),
                "read_multiband_files, interleaved bands" =>
                    (n; kw...) -> read_multiband_files(
                        path("packed", n),
                        num_samples;
                        num_bands=2,
                        unpack_samples! = multiband_unpacker(),
                        kw...,
                    ),
                "read_multiband_files, one file per band" =>
                    (n; kw...) ->
                        read_multiband_files(fill(path("iq16_", n), 2), num_samples; kw...),
            ]
            @testset "$name" for (name, read) in readers
                # Counts all tasks, so also the reader's. Minimum, as others may allocate too.
                allocated(n; kw...) = minimum(1:5) do _
                    @allocated count_chunks(read(n; kw...))
                end
                growth(; kw...) = allocated(many; kw...) - allocated(few; kw...)
                @test count_chunks(read(many)) == many
                # Not even a small object per additional chunk
                @test growth() < 16 * (many - few)
                # The measurement does see the matrices of the reader's task
                @test growth(; reuse_buffers=false) > 1000 * (many - few)
            end
        end
    end
end

end # module ReadFilesTest
