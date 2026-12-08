///|
pub fn Model::view(self : Model) -> String {
  let l = self.lay
  let parts : Array[String] = []
  parts.push(self.header_row())

  if self.help {
    for ln in self.help_panel(l.term_h - 2) {
      parts.push(ln)
    }
    parts.push(self.footer_row())
    return parts.join("\n")
  }

  if l.search_row {
    parts.push(self.search_row())
  }
  if l.tabs_row {
    parts.push(self.tabs_row())
  }
  if l.content_gap {
    parts.push(blank_line(l.term_w))
  }

  let list = self.list_panel(self.focused == Pane::PaneList)
  match l.mode {
    LayoutMode::ModeSplit => {
      let right = self.detail_panel(l.det_w, l.det_h, self.focused == Pane::PaneDetails)
      if l.ov_h > 0 {
        for ln in self.overview_panel(l.det_w, l.ov_h) {
          right.push(ln)
        }
      }
      for ln in join_cols(list, right) {
        parts.push(ln)
      }
    }
    LayoutMode::ModeStack => {
      for ln in list {
        parts.push(ln)
      }
      for ln in self.detail_panel(l.det_w, l.det_h, self.focused == Pane::PaneDetails) {
        parts.push(ln)
      }
    }
    LayoutMode::ModeList => {
      for ln in list {
        parts.push(ln)
      }
      if l.strip {
        parts.push(self.strip_row())
      }
    }
  }

  parts.push(self.footer_row())
  parts.join("\n")
}
