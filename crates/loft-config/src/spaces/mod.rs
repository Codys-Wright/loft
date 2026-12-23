//! Spaces: functional desktops across every display (docs/SPACES.md).
//!
//! - `model`: space documents → resolved spaces (templates, instances)
//! - `expr`: `${…}` interpolation in templates
//! - `roles`: display roles (ported from wallsets) and a space on a layout
//! - `apps`: a space's apps on a layout
//! - `edit`: writing space documents (create, patch, delete, reorder, capture)
//! - `kwin`: `space specs`, what loft-kwin starts and places

pub mod apps;
pub mod edit;
pub mod expr;
pub mod kwin;
pub mod model;
pub mod roles;
