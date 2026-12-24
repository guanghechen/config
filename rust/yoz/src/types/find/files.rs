use mlua::Error as LuaError;
use mlua::FromLua;
use mlua::Lua;
use mlua::Result as LuaResult;
use mlua::Value as LuaValue;

#[derive(Debug, Clone)]
pub struct IFindFilesSucceedResult {
    pub filepaths: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct IFindFilesOptions {
    pub cwd: String,
    pub flag_gitignore: bool,
    pub include_patterns: String,
    pub exclude_patterns: String,
}

impl FromLua for IFindFilesOptions {
    fn from_lua(value: LuaValue, _lua: &Lua) -> LuaResult<Self> {
        match value {
            LuaValue::Table(table) => Ok(Self {
                cwd: table.get("cwd")?,
                flag_gitignore: table.get("flag_gitignore")?,
                include_patterns: table.get("include_patterns")?,
                exclude_patterns: table.get("exclude_patterns")?,
            }),
            other => Err(LuaError::FromLuaConversionError {
                from: other.type_name(),
                to: "yoz.find.IFindFilesOptions".into(),
                message: Some("expected table".into()),
            }),
        }
    }
}
