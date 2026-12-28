using BenchmarkTools
using SignalChannels

# Samples per antenna channel in the replayed files
const FILE_NUM_SAMPLES = 2^22
const FILE_NUM_ANTENNAS = 2

const FILE_PATH = joinpath(mktempdir(), "replay")
for antenna in 1:FILE_NUM_ANTENNAS
    write("$(FILE_PATH)ComplexF32$antenna.dat", rand(ComplexF32, FILE_NUM_SAMPLES))
end

# Benchmark: replay the files, reading every sample once
run_replay(num_samples) =
    sum_chunks(read_from_file(FILE_PATH, num_samples, FILE_NUM_ANTENNAS))

function sum_chunks(chan::SignalChannel)
    total = zero(ComplexF32)
    for chunk in chan
        total += sum(chunk)
    end
    return total
end

SUITE["read_from_file"] = BenchmarkGroup()

for num_samples in (2048, 65536)
    SUITE["read_from_file"]["chunk=$num_samples"] = @benchmarkable run_replay($num_samples)
end
