## Reads an Ogg Opus file as it arrives and hands out its audio packets. Used on the
## decoder's own thread only. Mono or stereo (channel mapping 0) only, as the radio sends.
extends RefCounted

const SAMPLE_RATE := 48000

var channels := 0
var priming_samples := 0
var output_gain_q8 := 0
## Samples in the file once its last page is read (granule minus pre-skip); 0 until then.
var total_samples := 0
var finished := false
var error := ""

var _src
var _read_from := 0
var _buf := PackedByteArray()
var _serial := -1
var _last_granule := -1
var _partial := PackedByteArray()
var _packet_index := 0
var _packets: Array[PackedByteArray] = []


func _init(src) -> void:
	_src = src


func header_read() -> bool:
	return _packet_index >= 2


## Reads what has arrived. False on a file that isn't Ogg Opus.
func advance() -> bool:
	if not error.is_empty():
		return false
	# Read before the bytes: if the last bytes arrive meanwhile, the file is finished next time.
	var complete: bool = _src.complete() or _src.failed()
	var n: int = _src.length()
	if n > _read_from:
		_buf.append_array(_src.read(_read_from, n))
		_read_from = n
	if not _read_pages():
		return false
	if complete and _read_from >= _src.length() and not finished:
		finished = true
		if _last_granule > 0:
			total_samples = maxi(0, _last_granule - priming_samples)
	return true


## The next audio packet, or an empty array when none is ready.
func next_packet() -> PackedByteArray:
	return _packets.pop_front() if not _packets.is_empty() else PackedByteArray()


func packets_waiting() -> int:
	return _packets.size()


func _read_pages() -> bool:
	var pos := 0
	var length := _buf.size()
	while pos + 27 <= length and not finished:
		if _buf[pos] != 0x4F or _buf[pos + 1] != 0x67 or _buf[pos + 2] != 0x67 or _buf[pos + 3] != 0x53:
			error = "not_ogg"
			return false
		var flags := _buf[pos + 5]
		var granule := _buf.decode_s64(pos + 6)
		var page_serial := _buf.decode_u32(pos + 14)
		var segments := _buf[pos + 26]
		var header_len := 27 + segments
		if pos + header_len > length:
			break
		var body_start := pos + header_len
		var body_len := 0
		for s in segments:
			body_len += _buf[pos + 27 + s]
		if body_start + body_len > length:
			break
		if _serial < 0:
			_serial = page_serial
		if page_serial == _serial:
			if granule >= 0:
				_last_granule = granule
			var seg_off := body_start
			var run := 0
			for s in segments:
				var lace := _buf[pos + 27 + s]
				run += lace
				if lace < 255:
					var packet := _buf.slice(seg_off, seg_off + run)
					if not _partial.is_empty():
						_partial.append_array(packet)
						packet = _partial
						_partial = PackedByteArray()
					if not _on_packet(packet):
						return false
					seg_off += run
					run = 0
			if run > 0:
				_partial.append_array(_buf.slice(seg_off, seg_off + run))
			# The last page: its granule position says where the audio ends.
			if (flags & 0x04) != 0 and _last_granule > 0:
				total_samples = maxi(0, _last_granule - priming_samples)
		pos = body_start + body_len
	if pos > 0:
		_buf = _buf.slice(pos)
	return true


func _on_packet(p: PackedByteArray) -> bool:
	if _packet_index == 0:
		if p.size() < 19 or p.slice(0, 8).get_string_from_ascii() != "OpusHead":
			error = "not_opus"
			return false
		channels = p[9]
		priming_samples = p.decode_u16(10)
		output_gain_q8 = p.decode_s16(16)
		if channels < 1 or channels > 2 or p[18] != 0:
			error = "unsupported_channels"
			return false
	elif _packet_index >= 2 and p.size() > 0:
		_packets.append(p)
	_packet_index += 1
	return true
