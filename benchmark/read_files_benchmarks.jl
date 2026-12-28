using BenchmarkTools
using SignalChannels

# The readers are not in the baseline: AirspeedVelocity runs this script against both revisions
if isdefined(SignalChannels, :read_files)
    SUITE["read_files"] = BenchmarkGroup()

    # Samples per antenna channel, and the element type of `read_files` by default
    let num_samples = 2^22, dir = mktempdir()
        files = map(1:2) do antenna
            path = joinpath(dir, "antenna$antenna.dat")
            write(path, rand(Complex{Int16}, num_samples))
            path
        end
        uint8_file = joinpath(dir, "iq.uint8")
        write(uint8_file, rand(UInt8, 2num_samples))
        # Stops after the last chunk, not at the failing read behind it
        end_condition = num_samples

        # Benchmark: replay the files, reading every sample once
        function sum_all(channel::SignalChannel)
            total = 0
            for chunk in channel
                total += real(sum(chunk))
            end
            return total
        end
        # Lock-step, as the bands are read by one task
        function sum_all(channels::Tuple{SignalChannel,SignalChannel})
            total = 0
            for chunk in first(channels)
                total += real(sum(chunk)) + real(sum(take!(last(channels))))
            end
            return total
        end

        for chunk_size in (2048, 65536), reuse_buffers in (false, true)
            name = "chunk=$chunk_size" * (reuse_buffers ? ", reuse_buffers" : "")
            SUITE["read_files"]["read_files, $name"] = @benchmarkable $sum_all(
                read_files($files, $chunk_size, $end_condition; reuse_buffers=$reuse_buffers)
            )
            SUITE["read_files"]["read_multiband_files, $name"] = @benchmarkable $sum_all(
                read_multiband_files($files, $chunk_size, $end_condition; reuse_buffers=$reuse_buffers)
            )
            SUITE["read_files"]["read_uint8_iq_file, $name"] = @benchmarkable $sum_all(
                read_uint8_iq_file($uint8_file, $chunk_size, $end_condition; reuse_buffers=$reuse_buffers)
            )
        end
    end
end
