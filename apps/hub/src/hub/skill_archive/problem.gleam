//// Why an archive is not read.

import ffi

pub type Problem {
  TooLarge
  TooManyFiles
  Unsupported
  Corrupt
}

pub fn inflating(failure: ffi.InflateFailure) -> Problem {
  case failure {
    ffi.InflateTooLarge -> TooLarge
    ffi.InflateCorrupt -> Corrupt
  }
}
