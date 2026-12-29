module SoapySDRExtTest

using Test: @test, @testset, @test_throws, @test_skip, @test_broken

# Only run these tests if SoapySDR is available
if Base.find_package("SoapySDR") !== nothing
    using SignalChannels
    using SoapySDR
    using SoapySDR: Device, SoapySDRDeviceError
    using Unitful

    using SignalChannels: stream_data, SDRChannelConfig

    # TODO: always test with SoapyLoopback_jll once it supports TX -> RX
    # Depends on https://github.com/JuliaTelecom/SoapyLoopback/pull/3
    # and it needs to be roundtripped through Yggdrasil

    @testset "SoapySDR Extension" begin

        @testset "Loopback device tests" begin
            # Check if a loopback driver is available (either via JLL or SOAPY_SDR_PLUGIN_PATH)
            loopback_available = false
            has_tx_support = false

            # First check if custom plugin path provides loopback
            if haskey(ENV, "SOAPY_SDR_PLUGIN_PATH")
                # Custom plugin path - don't load JLL to avoid conflict
                # Assume if SOAPY_SDR_PLUGIN_PATH is set and points to a loopback build, it's available
                loopback_available = true
                has_tx_support = true  # Our custom build has TX support
            elseif Base.find_package("SoapyLoopback_jll") !== nothing
                # Load SoapyLoopback_jll to make the loopback driver available
                @eval using SoapyLoopback_jll
                loopback_available = true
                has_tx_support = false  # JLL driver doesn't have TX support
            end

            if !loopback_available
                @info "Skipping loopback tests: no loopback driver available"
                @test_skip false
            elseif Threads.nthreads() < 2
                @info "Skipping loopback tests: stream_data requires multiple threads"
                @test_throws ErrorException stream_data(
                    SoapySDR.KWArgs(),
                    SDRChannelConfig(sample_rate=1e6 * Unitful.Hz, frequency=1e9 * Unitful.Hz),
                    1,
                )
            else
                @testset "TX→RX loopback test" begin
                    # Test full TX→RX loopback: data written to TX should appear on RX
                    # Note: This test requires a loopback driver with TX support (custom build)
                    # The JLL-provided driver only supports RX, so this test will be skipped

                    if !has_tx_support
                        @info "Skipping TX→RX loopback: JLL driver doesn't support TX (use custom build with SOAPY_SDR_PLUGIN_PATH)"
                        @test_skip false
                    else
                        device_args = SoapySDR.KWArgs()
                        device_args["driver"] = "loopback"

                        config = SDRChannelConfig(
                            sample_rate=1e6 * Unitful.Hz,
                            frequency=100e6 * Unitful.Hz,
                        )

                        # Setup RX stream first to get MTU
                        stop_event = Base.Event()
                        rx_data_channel, rx_warning_channel = SignalChannels.stream_data(
                            ComplexF32,
                            device_args,
                            config,
                            stop_event;
                            leadin_buffers=0,
                        )

                        mtu = rx_data_channel.num_samples
                        @test mtu > 0

                        # Setup TX stream
                        tx_channel = SignalChannel{ComplexF32,1}(mtu, 10)
                        tx_stats_channel, tx_warning_channel = stream_data(device_args, config, tx_channel)

                        # Create test pattern with recognizable data
                        test_pattern = Matrix{ComplexF32}(zeros(ComplexF32, mtu, 1))
                        for i in 1:mtu
                            test_pattern[i, 1] = ComplexF32(i / mtu, (mtu - i) / mtu)
                        end

                        # Send test data via TX
                        put!(tx_channel, test_pattern)

                        # Wait for data to propagate through loopback
                        sleep(0.5)

                        # Receive data from RX
                        rx_buffer = nothing
                        for _ in 1:10
                            if isready(rx_data_channel)
                                rx_buffer = take!(rx_data_channel)
                                break
                            end
                            sleep(0.1)
                        end

                        # Cleanup
                        close(tx_channel)
                        notify(stop_event)

                        for _ in tx_stats_channel
                        end
                        for _ in tx_warning_channel
                        end
                        for _ in rx_data_channel
                        end
                        for _ in rx_warning_channel
                        end

                        # Verify loopback worked - TX data should match RX data exactly
                        @test rx_buffer !== nothing
                        if rx_buffer !== nothing
                            matches = sum(test_pattern[:, 1] .== rx_buffer[:, 1])
                            @test matches == mtu
                        end
                    end
                end

                @testset "RX-only stream_data test" begin
                    # Test that RX stream works and handles timeouts gracefully without TX
                    device_args = SoapySDR.KWArgs()
                    device_args["driver"] = "loopback"

                    config = SDRChannelConfig(
                        sample_rate=1e6 * Unitful.Hz,
                        frequency=1e9 * Unitful.Hz,
                    )

                    stop_event = Base.Event()
                    data_channel, warning_channel = SignalChannels.stream_data(
                        ComplexF32,
                        device_args,
                        config,
                        stop_event;
                        leadin_buffers=0,
                    )

                    @test data_channel.num_samples > 0

                    # Stop quickly - loopback RX will timeout without TX
                    sleep(0.1)
                    notify(stop_event)

                    for _ in data_channel
                    end
                    for _ in warning_channel
                    end

                    @test !isopen(data_channel)
                    @test !isopen(warning_channel)
                end

                @testset "TX-only stream_data test" begin
                    # Test that TX stream works independently
                    device_args = SoapySDR.KWArgs()
                    device_args["driver"] = "loopback"

                    config = SDRChannelConfig(
                        sample_rate=1e6 * Unitful.Hz,
                        frequency=1e9 * Unitful.Hz,
                    )

                    mtu = 1024
                    tx_channel = SignalChannel{ComplexF32,1}(mtu, 10)
                    stats_channel, warning_channel = stream_data(device_args, config, tx_channel)

                    # Send some data
                    buffer = Matrix{ComplexF32}(zeros(ComplexF32, mtu, 1))
                    buffer[1:10, 1] .= ComplexF32(1.0 + 1.0im)
                    put!(tx_channel, buffer)

                    close(tx_channel)

                    for _ in stats_channel
                    end
                    for _ in warning_channel
                    end

                    @test !isopen(stats_channel)
                    @test !isopen(warning_channel)
                end

                @testset "TX→RX chunk size variations" begin
                    # Test loopback with different chunk sizes relative to MTU
                    # This tests the rechunking logic in both TX and RX paths

                    if !has_tx_support
                        @info "Skipping chunk size tests: JLL driver doesn't support TX"
                        @test_skip false
                    else
                        device_args = SoapySDR.KWArgs()
                        device_args["driver"] = "loopback"

                        config = SDRChannelConfig(
                            sample_rate=1e6 * Unitful.Hz,
                            frequency=100e6 * Unitful.Hz,
                        )

                        # First, discover the device MTU
                        mtu = nothing
                        SoapySDR.Device(device_args) do dev
                            tx_ch = dev.tx[1]
                            tx_ch.sample_rate = config.sample_rate
                            stream = SoapySDR.Stream(ComplexF32, [tx_ch])
                            mtu = Int(stream.mtu)
                        end
                        @test mtu !== nothing
                        @test mtu > 0

                        # Test configurations: (tx_chunk_size, rx_chunk_size, description)
                        # Each tests different rechunking scenarios
                        test_configs = [
                            (mtu ÷ 4, mtu ÷ 4, "both smaller than MTU"),
                            (mtu, mtu, "both equal to MTU"),
                            (mtu * 2, mtu * 2, "both larger than MTU"),
                            (mtu ÷ 2, mtu, "TX smaller, RX equal"),
                            (mtu, mtu ÷ 2, "TX equal, RX smaller"),
                            (mtu ÷ 4, mtu * 2, "TX smaller, RX larger"),
                        ]

                        for (tx_chunk, rx_chunk, desc) in test_configs
                            @testset "$desc (TX=$tx_chunk, RX=$rx_chunk)" begin
                                # Calculate how many samples to send for a complete test
                                # We need at least 2 RX buffers worth of data to properly test rechunking
                                # Calculate how many TX buffers needed to fill at least 2 RX buffers
                                min_samples_needed = rx_chunk * 2
                                num_tx_buffers = max(4, cld(min_samples_needed, tx_chunk))
                                total_samples = tx_chunk * num_tx_buffers

                                # Setup RX stream with specified chunk size
                                stop_event = Base.Event()
                                rx_data_channel, rx_warning_channel = SignalChannels.stream_data(
                                    ComplexF32,
                                    device_args,
                                    config,
                                    stop_event;
                                    chunk_size=rx_chunk,
                                    leadin_buffers=0,
                                )

                                @test rx_data_channel.num_samples == rx_chunk

                                # Setup TX stream with specified chunk size
                                tx_channel = SignalChannel{ComplexF32,1}(tx_chunk, 10)
                                tx_stats_channel, tx_warning_channel = stream_data(device_args, config, tx_channel)

                                # Create and send test data with recognizable patterns
                                # Each buffer has a unique pattern based on buffer index
                                sent_data = ComplexF32[]
                                for buf_idx in 1:num_tx_buffers
                                    buffer = Matrix{ComplexF32}(zeros(ComplexF32, tx_chunk, 1))
                                    for i in 1:tx_chunk
                                        # Create pattern: real = buffer_idx, imag = sample position
                                        buffer[i, 1] = ComplexF32(buf_idx, i)
                                    end
                                    append!(sent_data, buffer[:, 1])
                                    put!(tx_channel, buffer)
                                end

                                # Wait for data to propagate
                                sleep(0.5)

                                # Collect received data
                                received_data = ComplexF32[]
                                timeout_count = 0
                                while length(received_data) < total_samples && timeout_count < 20
                                    if isready(rx_data_channel)
                                        rx_buffer = take!(rx_data_channel)
                                        append!(received_data, rx_buffer[:, 1])
                                        timeout_count = 0
                                    else
                                        sleep(0.1)
                                        timeout_count += 1
                                    end
                                end

                                # Cleanup
                                close(tx_channel)
                                notify(stop_event)

                                for _ in tx_stats_channel
                                end
                                for _ in tx_warning_channel
                                end
                                for _ in rx_data_channel
                                end
                                for _ in rx_warning_channel
                                end

                                # Verify we received the expected amount of data
                                @test length(received_data) >= total_samples

                                # Verify data integrity - the first total_samples should match
                                if length(received_data) >= total_samples
                                    matches = sum(sent_data .== received_data[1:total_samples])
                                    @test matches == total_samples
                                end
                            end
                        end
                    end
                end
            end
        end

        # The loopback device always fills the whole buffer, so test the step of the RX loop
        # from the read buffer to the output chunks with a fake `read!`.
        @testset "Short reads (chunk size $chunk_size, MTU $mtu)" for (chunk_size, mtu) in (
            (64, 64), (48, 64), (32, 64), (100, 64), (200, 64)
        )
            ext = Base.get_extension(SignalChannels, :SignalChannelsSoapySDRExt)
            capacity = 3
            max_outputs = cld(mtu, chunk_size) + 1
            # Runs of full reads (passthrough), of tiny reads that do not complete a chunk, reads
            # of nothing and errors. The third pattern gets back in step with the chunks.
            patterns = (
                [mtu, mtu, 10, mtu, 0, mtu - 10, mtu, 1, -1, mtu, mtu - 1],
                [mtu; mtu; mtu; mtu; fill(1, mtu)],
                [mtu ÷ 2, mtu ÷ 2, mtu, mtu, mtu, chunk_size > mtu ? 7 : chunk_size],
                [mtu],
            )
            for pattern in patterns
                reads = repeat(pattern, 20)
                num_total = sum(max.(reads, 0))
                chan = SignalChannel{ComplexF32,2}(chunk_size, capacity; spawn=true) do out
                    state = SignalChannels.RechunkState{ComplexF32,2}(
                        chunk_size, capacity + max_outputs + 2, max_outputs
                    )
                    input_buffers = [zeros(ComplexF32, mtu, 2) for _ in 1:capacity+2]
                    idx = 1
                    num_read = 0
                    for n in reads
                        nread, idx = ext._rx_step!(out, state, input_buffers, idx) do buff
                            # Everything behind the samples read is stale
                            buff .= -1
                            for i in 1:n
                                buff[i, 1] = num_read + i
                                buff[i, 2] = im * (num_read + i)
                            end
                            Cint(n)
                        end
                        nread == n || error("wrong return value")
                        num_read += max(n, 0)
                    end
                end
                # A slow consumer, so that the reads run ahead until the channel is full
                samples = Matrix{ComplexF32}[]
                for chunk in chan
                    sleep(0.001)
                    push!(samples, copy(chunk))
                end
                num_expected = num_total ÷ chunk_size * chunk_size
                @test reduce(vcat, samples) == [1:num_expected im * (1:num_expected)]
            end
        end

        # The TX loop with a fake device: `respond(attempt, num_samples)` gives the return value of
        # the write, and only the samples that it reports as written are kept.
        function transmit(respond, chunk_size, mtu, num_chunks; kwargs...)
            T = ComplexF32
            ext = Base.get_extension(SignalChannels, :SignalChannelsSoapySDRExt)
            sent = [T.((1:chunk_size) .+ (i - 1) * chunk_size, [1 2]) for i in 1:num_chunks]
            in = SignalChannel{T,2}(chunk_size, num_chunks)
            foreach(chunk -> put!(in, chunk), sent)
            close(in)
            stats = Channel{SignalChannels.TxStats}(1000)
            warnings = Channel{SignalChannels.StreamWarning}(1000)
            received = [zeros(T, 0, 2)]
            attempt = 0
            end_bursts = Bool[]
            task = Threads.@spawn ext._transmit!(in, stats, warnings, mtu, 1e6; kwargs...) do buff, offset, n, end_burst
                attempt += 1
                push!(end_bursts, end_burst)
                attempt < 10_000 || error("endless loop")
                result = respond(attempt, n)
                result > 0 && push!(received, buff[offset+1:offset+result, :])
                Cint(result)
            end
            total = fetch(task)
            close(stats)
            close(warnings)
            return (; sent=reduce(vcat, sent), received=reduce(vcat, received), total,
                stats=collect(stats), warnings=collect(warnings), attempt, end_bursts)
        end

        @testset "TX sends everything (chunk size $chunk_size, MTU $mtu)" for (chunk_size, mtu) in (
            (64, 64), (48, 64), (16, 64), (100, 64), (200, 64)
        )
            # 7 chunks: a rest that does not fill an MTU, unless the sizes are equal
            responses = (
                (_, n) -> n,                                            # full writes
                (_, n) -> min(n, 7),                                    # partial writes
                (i, n) -> isodd(i) ? SoapySDR.SOAPY_SDR_TIMEOUT : min(n, 40),
                (i, n) -> isodd(i) ? SoapySDR.SOAPY_SDR_UNDERFLOW : min(n, 40),
                (i, n) -> i % 4 == 0 ? min(n, 40) : 0,                  # nothing, several times
            )
            for respond in responses
                r = transmit(respond, chunk_size, mtu, 7)
                @test r.received == r.sent
                @test r.total == size(r.sent, 1)
                @test last(r.stats).total_samples == size(r.sent, 1)
                @test all(w -> w.type in (:timeout, :underflow), r.warnings)
                # Only the samples that do not fill an MTU end the burst
                @test issorted(r.end_bursts)
                @test last(r.end_bursts) == (size(r.sent, 1) % mtu != 0)
            end
        end

        @testset "TX warnings and dropped samples" begin
            # One warning per interruption
            r = transmit((i, n) -> i <= 5 ? SoapySDR.SOAPY_SDR_TIMEOUT : n, 64, 64, 3)
            @test [w.type for w in r.warnings] == [:timeout]
            @test r.received == r.sent

            # An error drops the rest of that buffer only
            r = transmit((i, n) -> i == 1 ? 10 : i == 2 ? SoapySDR.SOAPY_SDR_STREAM_ERROR : n, 64, 64, 3)
            @test r.received == r.sent[[1:10; 65:192], :]
            warning = only(r.warnings)
            @test warning.type == :error
            @test warning.error_code == SoapySDR.SOAPY_SDR_STREAM_ERROR
            @test occursin("dropped 54 samples", warning.error_string)

            # The first retry is immediate, the next ones wait at least 1 ms
            times = UInt64[]
            transmit((i, n) -> (push!(times, time_ns()); i % 4 == 0 ? n : SoapySDR.SOAPY_SDR_UNDERFLOW), 64, 64, 20)
            delays = reshape(times, 4, :)[2:4, :] .- reshape(times, 4, :)[1:3, :]
            @test minimum(delays[1, :]) < 1_000_000
            @test minimum(delays[2:3, :]) >= 1_000_000

            # It recovers from an interruption that is shorter than the limit
            t0 = time_ns()
            r = transmit((_, n) -> time_ns() - t0 < 300_000_000 ? 0 : n, 64, 64, 1; stall_limit_ns=10^10)
            @test r.received == r.sent
        end

        @testset "TX fails if the device takes no samples (returns $result)" for result in (0, SoapySDR.SOAPY_SDR_TIMEOUT)
            ext = Base.get_extension(SignalChannels, :SignalChannelsSoapySDRExt)
            in = SignalChannel{ComplexF32,1}(64, 5)
            foreach(_ -> put!(in, zeros(ComplexF32, 64, 1)), 1:5)
            stats = Channel{SignalChannels.TxStats}(10)
            warnings = Channel{SignalChannels.StreamWarning}(10)
            attempt = 0
            # The first buffer is written, the second one is not
            @test_throws "took no samples for 0.05 s, stopped after 64 transmitted samples" ext._transmit!(
                in, stats, warnings, 64, 1e6; stall_limit_ns=50_000_000
            ) do _, _, n, _
                attempt += 1
                attempt == 1 ? n : result
            end
            @test 2 < attempt < 100
            @test Base.n_avail(in) == 3  # the rest of the input is not consumed
            @test take!(warnings).type == :timeout
            @test isempty(warnings)
        end

        @testset "TX stops when an output channel is closed" begin
            ext = Base.get_extension(SignalChannels, :SignalChannelsSoapySDRExt)
            in = SignalChannel{ComplexF32,2}(64, 4)
            put!(in, zeros(ComplexF32, 64, 2))
            stats = Channel{SignalChannels.TxStats}(10)
            warnings = Channel{SignalChannels.StreamWarning}(10)
            task = Threads.@spawn ext._transmit!((_, _, _, _) -> 0, in, stats, warnings, 64, 1e6)
            take!(warnings)  # the device is being retried
            close(stats)
            put!(in, zeros(ComplexF32, 64, 2))
            @test timedwait(() -> istaskdone(task), 3) == :ok
            @test fetch(task) == 0
        end

        @testset "TX with a producer that reuses its buffers (chunk size $chunk_size)" for chunk_size in (16, 64, 100)
            # A slow device, so that the producer runs ahead until the channel is full
            ext = Base.get_extension(SignalChannels, :SignalChannelsSoapySDRExt)
            in = SignalChannel{ComplexF32,1}(chunk_size, 2; spawn=true) do out
                pool = SignalChannels.BufferPool(out)
                for i in 1:60
                    buff = SignalChannels.next_buffer!(pool)
                    buff .= i
                    put!(out, buff)
                end
            end
            received = ComplexF32[]
            stats = Channel{SignalChannels.TxStats}(1000)
            warnings = Channel{SignalChannels.StreamWarning}(10)
            ext._transmit!(in, stats, warnings, 64, 1e6) do buff, offset, n, _
                sleep(0.002)
                append!(received, @view buff[offset+1:offset+n, 1])
                n
            end
            @test received == repeat(1:60; inner=chunk_size)
        end

        @testset "RX step: passthrough and allocations" begin
            ext = Base.get_extension(SignalChannels, :SignalChannelsSoapySDRExt)
            function run_steps!(rx_step!::F, chan, state, input_buffers, nread, num_steps) where {F}
                idx = 1
                for _ in 1:num_steps
                    _, idx = rx_step!(_ -> nread, chan, state, input_buffers, idx)
                    while isready(chan)
                        take!(chan)
                    end
                end
            end
            for chunk_size in (64, 48), nread in (64, 63)
                chan = SignalChannel{ComplexF32,2}(chunk_size, 4)
                state = SignalChannels.RechunkState{ComplexF32,2}(chunk_size, 9, 3)
                input_buffers = [zeros(ComplexF32, 64, 2) for _ in 1:6]
                run_steps!(ext._rx_step!, chan, state, input_buffers, nread, 10)
                # Nothing per step (the call itself is dynamic here and may allocate)
                num_bytes = @allocated run_steps!(ext._rx_step!, chan, state, input_buffers, nread, 1000)
                @test num_bytes < 1000
            end

            # Zero-copy for full reads, in turn
            chan = SignalChannel{ComplexF32,2}(64, 4)
            state = SignalChannels.RechunkState{ComplexF32,2}(64, 8, 2)
            input_buffers = [zeros(ComplexF32, 64, 2) for _ in 1:6]
            idx = 1
            for i in 1:4
                _, idx = ext._rx_step!(_ -> 64, chan, state, input_buffers, idx)
                @test take!(chan) === input_buffers[i]
            end
        end

        @testset "Method signatures" begin
            # Test that stream_data accepts SDRChannelConfig and Union{Event, Integer} as end condition
            found_stream_data = false
            for m in methods(stream_data)
                sig = m.sig
                if sig isa UnionAll
                    sig = sig.body
                end
                # Check if this is a method with SDRChannelConfig
                if sig <: Tuple{typeof(stream_data),Any,SignalChannels.SDRChannelConfig,Union{Base.Event,Integer}}
                    found_stream_data = true
                    break
                end
            end
            @test found_stream_data
        end
    end
else
    @testset "SoapySDR Extension (Skipped)" begin
        @info "SoapySDR not installed. Install with: using Pkg; Pkg.add(\"SoapySDR\")"
        @test true  # No-op test to indicate tests were skipped
    end
end

end # module SoapySDRExtTest
