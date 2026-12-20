use mlua::prelude::*;

#[derive(Debug, Clone)]
pub struct IDictSearchOptions {
    pub keyword: String,
    pub language: String,
    pub max_items: usize,
}

impl FromLua for IDictSearchOptions {
    fn from_lua(value: LuaValue, _lua: &Lua) -> LuaResult<Self> {
        match value {
            LuaValue::Table(table) => {
                let keyword = table.get::<Option<String>>("keyword")?.unwrap_or_default();
                let language = table
                    .get::<Option<String>>("language")?
                    .unwrap_or_else(|| "en".to_string());
                let max_items = table
                    .get::<Option<u32>>("max_items")?
                    .map(|value| value.max(1) as usize)
                    .unwrap_or(20);

                Ok(Self {
                    keyword,
                    language,
                    max_items,
                })
            }
            LuaValue::Nil => Err(LuaError::FromLuaConversionError {
                from: "nil",
                to: "IDictSearchOptions".to_string(),
                message: Some("expected dictionary search options".into()),
            }),
            other => Err(LuaError::FromLuaConversionError {
                from: other.type_name(),
                to: "IDictSearchOptions".to_string(),
                message: Some("expected table".into()),
            }),
        }
    }
}
