//! Canonical, transport-independent HTTP primitive module.
//!
//! Dependency direction is intentionally one-way: headers has only stdlib
//! protocol aliases/validation, request and response depend on headers, and
//! this entry point re-exports their public contracts. No socket, router,
//! application, or runtime ownership is introduced here.
pub const headers = @import("headers.zig");
pub const request = @import("request.zig");
pub const response = @import("response.zig");
pub const websocket = @import("websocket.zig");
pub const cors = @import("cors.zig");
pub const multipart = @import("multipart.zig");
pub const form = @import("form.zig");

pub const Method = headers.Method;
pub const Status = headers.Status;
pub const Header = headers.Header;
pub const max_target_bytes = headers.max_target_bytes;
pub const isToken = headers.isToken;
pub const isHeaderValue = headers.isHeaderValue;

pub const Request = request.Request;
pub const Response = response.Response;
pub const BodyStream = response.BodyStream;
pub const CorsPolicy = cors.Policy;
pub const Form = form.Form;
pub const FormField = form.Field;
pub const FormFieldRange = form.FieldRange;
pub const FormLimits = form.Limits;
pub const MultipartPart = multipart.Part;
pub const MultipartLimits = multipart.Limits;

test {
    _ = headers;
    _ = request;
    _ = response;
    _ = cors;
    _ = multipart;
    _ = form;
}
