//! Raw DEFLATE (RFC 1951) for the ZIP archives lfm writes (`lib/base/zip.ml`): .xlsx, EPUB and the
//! store packages. Each input is compressed on its own, with flate2 over zlib-rs, and answered with
//! the CRC-32 of its bytes, which the archive's headers name. Inputs are independent, so a request
//! worth it is spread over threads. The same input at the same level is the same bytes, on every
//! platform: zlib-rs's matching is the same everywhere, only its speed differs.
use crate::util::{par_map, Blob, Frame, Writer};
use flate2::{Compression, Crc};
use serde::{Deserialize, Serialize};
use std::io::Write;

#[derive(Deserialize)]
struct Request {
    /// zlib's levels: 1 (fastest) to 9 (smallest).
    level: u32,
    inputs: Vec<Blob>,
}

#[derive(Serialize)]
struct Output {
    crc: u32,
    data_blob: Blob,
}

#[derive(Serialize)]
struct Response {
    outputs: Vec<Output>,
}

/// The bytes, in all, from which compressing is worth threads (each takes about 10 µs to start; a
/// megabyte takes a few milliseconds at level 6).
const PARALLEL_BYTES: usize = 1 << 17;

fn one(level: u32, data: &[u8]) -> Result<(u32, Vec<u8>), String> {
    let mut crc = Crc::new();
    crc.update(data);
    let mut e = flate2::write::DeflateEncoder::new(Vec::with_capacity(data.len() / 4 + 64), Compression::new(level));
    e.write_all(data).map_err(|x| x.to_string())?;
    Ok((crc.sum(), e.finish().map_err(|x| x.to_string())?))
}

pub fn compress(frame: &Frame) -> Result<Vec<u8>, String> {
    let req: Request = serde_json::from_slice(frame.header).map_err(|e| format!("bad request: {e}"))?;
    if !(1..=9).contains(&req.level) {
        return Err(format!("level {} is not 1 to 9", req.level));
    }
    let inputs = req.inputs.iter().map(|&b| frame.blob(b)).collect::<Result<Vec<_>, _>>()?;
    let bytes: usize = inputs.iter().map(|d| d.len()).sum();
    let f = |d: &&[u8]| one(req.level, d);
    let done = if bytes >= PARALLEL_BYTES && inputs.len() > 1 {
        par_map(&inputs, f, |_, m| Err(format!("panic: {m}")))
    } else {
        inputs.iter().map(f).collect()
    };
    let done = done.into_iter().collect::<Result<Vec<_>, _>>()?;
    let mut w = Writer::default();
    let outputs = done.iter().map(|(crc, z)| Output { crc: *crc, data_blob: w.place(z.len()) }).collect();
    w.finish(&Response { outputs }, done.iter().map(|(_, z)| z.as_slice()))
}

#[cfg(test)]
mod tests {
    use std::io::Read;

    #[test]
    fn round_trip_crc_and_the_same_bytes_again() {
        let text = "<row r=\"1\"><c r=\"A1\" s=\"3\"><v>12.5</v></c></row>".repeat(500);
        let (crc, z) = super::one(6, text.as_bytes()).unwrap();
        let (crc2, z2) = super::one(6, text.as_bytes()).unwrap();
        assert_eq!((crc, &z), (crc2, &z2));
        assert!(z.len() * 10 < text.len());
        let mut back = String::new();
        flate2::read::DeflateDecoder::new(&z[..]).read_to_string(&mut back).unwrap();
        assert_eq!(back, text);
        assert_eq!(super::one(1, b"123456789").unwrap().0, 0xCBF43926);
    }
}
