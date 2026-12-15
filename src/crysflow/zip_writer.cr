require "json"

module Crysflow
  # Minimal ZIP writer (stored entries, no compression) for flow exports.
  # Deterministic, dependency-free; enough for project archives.
  module ZipWriter
    LFH_SIGNATURE  = 0x04034b50_u32 # local file header
    CDH_SIGNATURE  = 0x02014b50_u32 # central directory header
    EOCD_SIGNATURE = 0x06054b50_u32

    # CRC32 (IEEE) table generated once.
    @@table : Array(UInt32)?

    def self.table : Array(UInt32)
      @@table ||= begin
        table = Array(UInt32).new(256)
        256.times do |n|
          c = n.to_u32
          8.times do
            c = (c & 1) != 0 ? (0xEDB88320_u32 ^ (c >> 1)) : (c >> 1)
          end
          table[n] = c
        end
        table
      end
    end

    def self.crc32(bytes : Bytes) : UInt32
      crc = 0xFFFFFFFF_u32
      bytes.each do |byte|
        crc = table[((crc ^ byte) & 0xFF)] ^ (crc >> 8)
      end
      crc ^ 0xFFFFFFFF_u32
    end

    # entries: {filename => content}
    def self.build(entries : Hash(String, String)) : Bytes
      io = IO::Memory.new
      central = [] of Tuple(String, UInt32, UInt32, Int32) # name, crc, size, offset

      entries.each do |name, content|
        data = content.to_slice
        crc = crc32(data)
        offset = io.pos.to_i32

        io.write_bytes(LFH_SIGNATURE, IO::ByteFormat::LittleEndian)
        io.write_bytes(20_u16, IO::ByteFormat::LittleEndian) # version needed
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # flags
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # method: stored
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # time
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # date
        io.write_bytes(crc, IO::ByteFormat::LittleEndian)
        io.write_bytes(data.size.to_u32, IO::ByteFormat::LittleEndian)
        io.write_bytes(data.size.to_u32, IO::ByteFormat::LittleEndian)
        io.write_bytes(name.bytesize.to_u16, IO::ByteFormat::LittleEndian)
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # extra length
        io << name
        io.write(data)

        central << {name, crc, data.size.to_u32, offset}
      end

      cd_start = io.pos.to_i32
      central.each do |name, crc, size, offset|
        io.write_bytes(CDH_SIGNATURE, IO::ByteFormat::LittleEndian)
        io.write_bytes(20_u16, IO::ByteFormat::LittleEndian) # version made by
        io.write_bytes(20_u16, IO::ByteFormat::LittleEndian) # version needed
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # flags
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # method
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # time
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)  # date
        io.write_bytes(crc, IO::ByteFormat::LittleEndian)
        io.write_bytes(size, IO::ByteFormat::LittleEndian) # compressed
        io.write_bytes(size, IO::ByteFormat::LittleEndian) # uncompressed
        io.write_bytes(name.bytesize.to_u16, IO::ByteFormat::LittleEndian)
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # extra
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # comment
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # disk number
        io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # internal attrs
        io.write_bytes(0_u32, IO::ByteFormat::LittleEndian) # external attrs
        io.write_bytes(offset.to_u32, IO::ByteFormat::LittleEndian)
        io << name
      end
      cd_size = io.pos.to_i32 - cd_start

      io.write_bytes(EOCD_SIGNATURE, IO::ByteFormat::LittleEndian)
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # disk
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # cd disk
      io.write_bytes(central.size.to_u16, IO::ByteFormat::LittleEndian)
      io.write_bytes(central.size.to_u16, IO::ByteFormat::LittleEndian)
      io.write_bytes(cd_size.to_u32, IO::ByteFormat::LittleEndian)
      io.write_bytes(cd_start.to_u32, IO::ByteFormat::LittleEndian)
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian) # comment length

      io.to_slice
    end
  end
end
