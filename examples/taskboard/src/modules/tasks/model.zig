//! Task domain model exposed to the Taskboard module.
const store = @import("../../store.zig");

pub const max_tasks = store.max_tasks;
pub const max_title_bytes = store.max_title_bytes;
pub const Task = store.Task;
pub const View = store.View;
pub const Store = store.Store;
