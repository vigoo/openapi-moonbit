// Contract for `vigoo/openapi_client_runtime/stream` (plan 7.7).

///|
declare pub fn StreamingResponse::new(
  status~ : Int32,
  headers~ : @runtime.Headers,
  body~ : &ByteStream,
) -> StreamingResponse

///|
declare pub fn StreamingResponse::status(self : StreamingResponse) -> Int32

///|
declare pub fn StreamingResponse::headers(
  self : StreamingResponse,
) -> @runtime.Headers

///|
declare pub fn StreamingResponse::body(self : StreamingResponse) -> &ByteStream

///|
declare pub async fn StreamingResponse::read_all(
  self : StreamingResponse,
  max_bytes? : Int32,
) -> Bytes raise @runtime.TransportError

///|
declare pub fn StreamingResponse::close(self : StreamingResponse) -> Unit

///|
declare pub fn ChunkedByteStream::from_chunks(
  chunks : Array[Bytes],
) -> ChunkedByteStream

///|
declare pub fn ChunkedByteStream::from_bytes(data : Bytes) -> ChunkedByteStream

///|
declare pub fn[T] BufferedStreamingTransport::new(
  inner : T,
) -> BufferedStreamingTransport[T]

///|
declare pub fn BinaryStream::new(body : &ByteStream) -> BinaryStream

///|
declare pub async fn BinaryStream::next(
  self : BinaryStream,
) -> Bytes? raise @runtime.TransportError

///|
declare pub async fn BinaryStream::read_all(
  self : BinaryStream,
) -> Bytes raise @runtime.TransportError

///|
declare pub fn BinaryStream::close(self : BinaryStream) -> Unit

///|
declare pub fn SseStream::new(
  body : &ByteStream,
  max_line_bytes~ : Int32 = DEFAULT_MAX_LINE_BYTES,
  max_event_bytes~ : Int32 = 4194304,
) -> SseStream

///|
declare pub fn SseStream::last_event_id(self : SseStream) -> String?

///|
declare pub fn SseStream::retry_ms(self : SseStream) -> Int32?

///|
declare pub async fn SseStream::next(
  self : SseStream,
) -> SseEvent? raise @runtime.TransportError

///|
declare pub fn SseStream::close(self : SseStream) -> Unit

///|
declare pub fn[T : @cjson.FromJson] NdjsonStream::new(
  body : &ByteStream,
  max_line_bytes~ : Int32 = DEFAULT_MAX_LINE_BYTES,
) -> NdjsonStream[T]

///|
declare pub fn[T] NdjsonStream::with_decoder(
  body : &ByteStream,
  decode : (@cjson.Json, @cjson.DecodeContext) -> T raise @cjson.JsonDecodeError,
  max_line_bytes~ : Int32 = DEFAULT_MAX_LINE_BYTES,
) -> NdjsonStream[T]

///|
declare pub async fn[T] NdjsonStream::next(
  self : NdjsonStream[T],
) -> T? raise StreamDecodeError

///|
declare pub fn[T] NdjsonStream::close(self : NdjsonStream[T]) -> Unit
