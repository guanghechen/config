use mlua::prelude::*;

#[derive(Debug, Clone, PartialEq)]
pub struct IMatchLocation {
    pub offset: usize,
    pub lnum: usize,
    pub col: usize,
    pub line: String,
}

impl IntoLua for IMatchLocation {
    fn into_lua(self, lua: &Lua) -> LuaResult<LuaValue> {
        let table = lua.create_table()?;
        table.set("offset", self.offset)?;
        table.set("lnum", self.lnum)?;
        table.set("col", self.col)?;
        table.set("line", self.line)?;
        Ok(LuaValue::Table(table))
    }
}
