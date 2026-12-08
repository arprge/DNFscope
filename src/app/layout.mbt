///|
let min_width : Int = 30

///|
let min_height : Int = 8

///|
let split_min_w : Int = 72

///|
#derive(Eq, Debug)
pub(all) enum LayoutMode {
  ModeList
  ModeStack
  ModeSplit
}

///|
pub(all) struct Layout {
  term_w : Int
  term_h : Int
  icons : Bool
  mode : LayoutMode
  tabs_row : Bool
  search_row : Bool
  content_gap : Bool
  avail : Int
  list_w : Int
  list_h : Int
  list_inner_w : Int
  body_h : Int
  det_w : Int
  det_h : Int
  ov_h : Int
  strip : Bool
  show_date : Bool
}

///|
pub fn compute_layout(
  w_in : Int,
  h_in : Int,
  icons : Bool,
  split_w_in : Int,
  stack_detail_h_in : Int,
  overview_h_in : Int,
) -> Layout {
  let w = max_int(w_in, min_width)
  let h = max_int(h_in, min_height)
  let tabs_row = h >= 9
  let search_row = h >= 14
  let content_gap = h >= 5
  let avail = h - 2 - bool_int(tabs_row) - bool_int(search_row) - bool_int(content_gap)

  let mut mode = LayoutMode::ModeList
  let mut list_w = w
  let mut list_h = 0
  let mut det_w = 0
  let mut det_h = 0
  let mut ov_h = 0
  let mut strip = false

  if w >= split_min_w && avail >= 10 {
    mode = LayoutMode::ModeSplit
    let sw = if split_w_in == 0 { w * 40 / 100 } else { split_w_in }
    det_w = clamp(sw, 32, min_int(56, w - 40))
    list_w = w - det_w
    list_h = avail
    det_h = avail
    if avail >= 18 {
      let oh = if overview_h_in == 0 { 7 } else { overview_h_in }
      ov_h = clamp(oh, 4, avail - 6)
      det_h = avail - ov_h
    }
  } else if avail >= 14 {
    mode = LayoutMode::ModeStack
    det_w = w
    let sdh = if stack_detail_h_in == 0 {
      if avail >= 18 {
        8
      } else {
        6
      }
    } else {
      stack_detail_h_in
    }
    det_h = clamp(sdh, 6, avail - 6)
    list_w = w
    list_h = avail - det_h
  } else {
    mode = LayoutMode::ModeList
    list_w = w
    strip = avail >= 5
    list_h = avail - bool_int(strip)
  }

  let list_inner_w = list_w - 2
  let body_h = max_int(1, list_h - 2)
  let show_date = list_inner_w >= 40
  {
    term_w: w,
    term_h: h,
    icons,
    mode,
    tabs_row,
    search_row,
    content_gap,
    avail,
    list_w,
    list_h,
    list_inner_w,
    body_h,
    det_w,
    det_h,
    ov_h,
    strip,
    show_date,
  }
}
