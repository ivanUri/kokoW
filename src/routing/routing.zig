//! Stable routing module entry point.
//!
//! Import this module for the routing subsystem as a whole. Its submodules
//! are explicit so dependency reviews can distinguish parameter storage from
//! pattern matching.
pub const matcher = @import("matcher.zig");
pub const params = @import("params.zig");
pub const router = @import("router.zig");
pub const path = @import("path.zig");
pub const index = @import("index.zig");

pub const Param = router.Param;
pub const Params = router.Params;
pub const Route = router.Route;
pub const Group = router.Group;
pub const group = router.group;
pub const validate = router.validate;
pub const overlaps = router.overlaps;
pub const match = router.match;
pub const specificity = router.specificity;
pub const ambiguityScore = router.ambiguityScore;
pub const decodePath = path.decodePath;
pub const parseQuery = path.parseQuery;
pub const QueryParams = path.QueryParams;
pub const QueryRange = path.QueryRange;
pub const RouteIndex = index.Index;
