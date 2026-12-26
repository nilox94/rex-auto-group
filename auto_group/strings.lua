local M = {}

M.en = {
  action_title = "Auto Group Sessions",
  action_desc = "Group tabs into project sessions, and optionally collapse others",
  pick_title = "Auto Group Sessions",
  pick_placeholder = "Choose how to organize (Esc to cancel — never closes running tabs)",
  opt_group_title = "Group by project (keep all expanded)",
  opt_group_sub = "Move misplaced tabs into project sessions without collapsing the sidebar",
  opt_group_collapse_title = "Group by project and collapse others",
  opt_group_collapse_sub = "Group tabs and collapse non-active sessions",
  opt_collapse_only_title = "Collapse other sessions only",
  opt_collapse_only_sub = "Keep current sessions as-is and fold non-active ones",
  badge_default = "Default",
  preview_fmt = "%d tabs -> %s",
  preview_more = "+%d more",
  preview_none = "already grouped",
  preview_move = "move %s: %s -> %s",
  preview_create = "create %s",
  preview_rename = "rename %s -> %s",
  preview_destroy = "destroy %s",
  preview_label = "label %s -> %s",
  preview_skip = "skip %s: %s",
  skip_panes = "panes disagree",
  err_list_sessions = "Failed to list sessions: ",
  err_attach_all = "Failed to attach to every session: ",
  err_view_session = "Failed to view session %s: ",
  remote_title = "Auto Group",
  remote_body = "Turn on Remote Control in Rex Settings → General. Auto Group needs it so the shortcut can keep the current tab selected after a rewrite.",
}

M.zh = {
  action_title = "自动归类会话 (Auto Group)",
  action_desc = "按项目目录自动归类标签页，并可选择折叠其他会话",
  pick_title = "自动归类会话",
  pick_placeholder = "选择整理方式（Esc 取消，不会关闭任何正在运行的标签页）",
  opt_group_title = "按项目归类（保持全部展开）",
  opt_group_sub = "把放错位置的标签页移到项目会话，不折叠侧边栏",
  opt_group_collapse_title = "按项目归类并折叠其他会话",
  opt_group_collapse_sub = "归类标签页，并收起非当前会话",
  opt_collapse_only_title = "仅折叠其他会话",
  opt_collapse_only_sub = "不改动现有会话和标签页分组",
  badge_default = "默认",
  preview_fmt = "%d 个标签页 → %s",
  preview_more = "等共 %d 组",
  preview_none = "已经归类好",
  preview_move = "移动 %s：%s → %s",
  preview_create = "创建 %s",
  preview_rename = "重命名 %s → %s",
  preview_destroy = "删除 %s",
  preview_label = "标记 %s → %s",
  preview_skip = "跳过 %s：%s",
  skip_panes = "分栏目录不一致",
  err_list_sessions = "无法读取会话列表: ",
  err_attach_all = "无法连接全部会话: ",
  err_view_session = "无法读取会话 %s: ",
  remote_title = "自动归类",
  remote_body = "请在 Rex 设置 → 通用 中打开远程控制。快捷键整理后需要它，才能继续停留在当前标签页。",
}

function M.resolve(locale)
  if locale == "zh" or locale == "zh-CN" or locale == "zh_CN" then
    return M.zh
  end
  if locale == "en" then
    return M.en
  end
  if locale == "auto" or locale == nil then
    local env_lang = os.getenv("LC_ALL") or os.getenv("LANG") or ""
    if env_lang:lower():match("^zh") then
      return M.zh
    end
  end
  return M.en
end

return M
