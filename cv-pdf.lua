-- cv-pdf.lua
-- Turns the web CV layout (cv.qmd) into a clean printable CV when Quarto
-- renders the Typst/PDF version. It does nothing for the HTML page.
--
--   .cv-item    -> two-column row: date on the left, details on the right
--   .chips      -> one line of items separated by middle dots
--   .card-grid  -> bullet list ("Ph.D.: $60,000+")
--   .link-row, .note-box -> left out (the PDF header has the links)
--   links to other .qmd pages -> full website URLs

local site = "https://drlyndonduff.github.io/"

if not quarto.doc.is_format("typst") then
  return {}
end

local function typ(s) return pandoc.RawBlock("typst", s) end

local function has(el, cls) return el.classes:includes(cls) end

local function cv_item(div)
  local date = ""
  local body = pandoc.Blocks({})
  for _, b in ipairs(div.content) do
    local is_date = false
    if b.t == "Para" or b.t == "Plain" then
      for _, inl in ipairs(b.content) do
        if inl.t == "Span" and has(inl, "cv-date") then
          date = pandoc.utils.stringify(inl)
          is_date = true
        end
      end
    end
    if not is_date then
      if b.t == "Div" then body:extend(b.content) else body:insert(b) end
    end
  end
  local out = pandoc.Blocks({
    typ('#cvitem[' .. date:gsub("([%[%]#$\\*_])", "\\%1") .. '][')
  })
  out:extend(body)
  out:insert(typ(']'))
  return out
end

local function chips(div)
  local items = {}
  div:walk({
    Span = function(s)
      if has(s, "chip") then items[#items + 1] = pandoc.utils.stringify(s) end
    end
  })
  local inl = pandoc.Inlines({})
  for i, t in ipairs(items) do
    if i > 1 then inl:extend({ pandoc.Str(" ·"), pandoc.Space() }) end
    inl:insert(pandoc.Str(t))
  end
  return pandoc.Para(inl)
end

local function card_grid(div)
  local items = {}
  for _, tile in ipairs(div.content) do
    if tile.t == "Div" then
      local amount, label = "", ""
      for _, b in ipairs(tile.content) do
        if b.t == "Header" then amount = pandoc.utils.stringify(b)
        elseif b.t == "Para" or b.t == "Plain" then label = pandoc.utils.stringify(b) end
      end
      items[#items + 1] = { pandoc.Plain({ pandoc.Strong(label .. ":"), pandoc.Space(), pandoc.Str(amount) }) }
    end
  end
  return pandoc.BulletList(items)
end

-- ---------------------------------------------------------------------------
-- Full publication list for the PDF, read from publications.qmd so the list
-- lives in one place. Each .pub block on that page becomes one CV row:
--   published:      [year]  Authors. Year. Title. Journal vol, pages. doi:...
--   under review:   [Under review]   Authors. Title. Journal.
--   in preparation: [In prep.]       Authors. Title.
-- ---------------------------------------------------------------------------

local function trim_space(inl)
  while #inl > 0 and (inl[1].t == "Space" or inl[1].t == "SoftBreak") do inl:remove(1) end
  while #inl > 0 and (inl[#inl].t == "Space" or inl[#inl].t == "SoftBreak") do inl:remove(#inl) end
  return inl
end

local function pub_row(div, year)
  local status, venue, title, people, doi = "", nil, nil, nil, nil
  for _, b in ipairs(div.content) do
    if b.t == "Para" or b.t == "Plain" then
      local is_meta = false
      for _, inl in ipairs(b.content) do
        if inl.t == "Span" and has(inl, "pub-status") then status = pandoc.utils.stringify(inl); is_meta = true end
        if inl.t == "Span" and has(inl, "pub-venue") then venue = pandoc.utils.stringify(inl); is_meta = true end
        if inl.t == "Span" and has(inl, "pub-title") then title = inl.content; is_meta = true end
        if inl.t == "Link" and inl.target:match("doi%.org/") then
          doi = inl.target:match("doi%.org/(.+)$"); is_meta = true
        end
      end
      if not is_meta then people = b.content end
    end
  end

  -- Split the citation line into authors and the journal part (vol, pages),
  -- which starts at the italic journal name
  local authors, journal = pandoc.Inlines({}), pandoc.Inlines({})
  local in_journal = false
  for _, inl in ipairs(people or {}) do
    if not in_journal and inl.t == "Emph" and venue
       and pandoc.utils.stringify(inl):sub(1, #venue) == venue then
      in_journal = true
    end
    if in_journal then journal:insert(inl) else authors:insert(inl) end
  end
  trim_space(authors); trim_space(journal)

  local tbd = pandoc.utils.stringify(authors):match("^Author list") ~= nil
  local cite = pandoc.Inlines({})
  local function add(inls) if #cite > 0 then cite:insert(pandoc.Space()) end cite:extend(inls) end

  if not tbd then add(authors) end
  if status == "Published" and year then add({ pandoc.Str(year .. ".") }) end
  if title then add(title) end
  if #journal > 0 then
    add(journal)
  elseif venue and status ~= "Published" then
    add({ pandoc.Emph({ pandoc.Str(venue) }), pandoc.Str(".") })
  end
  if doi then
    add({ pandoc.Link({ pandoc.Str("doi:" .. doi) }, "https://doi.org/" .. doi) })
  end
  if tbd then add({ pandoc.Str("(Author list to be determined.)") }) end

  local label = (status == "Published" and year) or (status == "In preparation" and "In prep.") or status
  return pandoc.Blocks({
    typ('#cvitem[' .. label:gsub("([%[%]#$\\*_])", "\\%1") .. '][#set par(justify: false)'),
    pandoc.Para(cite),
    typ(']'),
  })
end

local function publication_blocks()
  local dir = (quarto.project and quarto.project.directory) or "."
  local f = io.open(pandoc.path.join({ dir, "publications.qmd" }), "r")
  if not f then return nil end
  local src = f:read("a"); f:close()
  local pubs = pandoc.read(src, "markdown").blocks

  local out, year = pandoc.Blocks({}), nil
  for _, b in ipairs(pubs) do
    if b.t == "Header" and b.level == 2 then
      -- "Peer-reviewed publications" / "Manuscripts in progress" subheadings
      out:insert(pandoc.Header(4, b.content))
    elseif b.t == "Header" and b.level == 3 then
      year = pandoc.utils.stringify(b)
    elseif b.t == "Div" and has(b, "pub") then
      out:extend(pub_row(b, year))
    end
  end
  return out
end

-- Swap the short "see the Publications page" note in the CV for the full list
local function insert_publications(blocks)
  local start
  for i, b in ipairs(blocks) do
    if b.t == "Header" and pandoc.utils.stringify(b) == "Publications" then start = i; break end
  end
  if not start then return blocks end
  local list = publication_blocks()
  if not list then return blocks end

  local level = blocks[start].level
  local stop = #blocks + 1
  for i = start + 1, #blocks do
    if blocks[i].t == "Header" and blocks[i].level <= level then stop = i; break end
  end
  local out = pandoc.Blocks({})
  for i = 1, start do out:insert(blocks[i]) end
  out:extend(list)
  for i = stop, #blocks do out:insert(blocks[i]) end
  return out
end

return {
  {
    Div = function(div)
      if has(div, "link-row") or has(div, "note-box") then return {} end
      if has(div, "cv-item") then return cv_item(div) end
      if has(div, "chips") then return chips(div) end
      if has(div, "card-grid") then return card_grid(div) end
    end,

    Link = function(link)
      local page = link.target:match("^([%w_%-]+)%.qmd$")
      if page then link.target = site .. page .. ".html" end
      return link
    end,

    Pandoc = function(doc)
      doc.blocks = insert_publications(doc.blocks)
      doc.blocks:insert(1, typ([[
#let cvgreen = rgb("#2f4f2a")
#let cvmuted = rgb("#5f6658")
#let cvitem(date, body) = block(breakable: true, above: 0.9em, below: 0.9em,
  grid(columns: (7.2em, 1fr), column-gutter: 1em,
    text(fill: cvmuted, weight: "bold", date), body))
// Quarto may shift heading levels for Typst, so style by depth:
// sections (## in cv.qmd) get a green rule, subsections (####) green bold
#show heading: it => {
  if it.level <= 2 {
    block(above: 1.4em, below: 0.7em, width: 100%, sticky: true)[
      #set text(fill: cvgreen, size: 1.15em, weight: "bold")
      #it.body
      #v(-0.55em)
      #line(length: 100%, stroke: 0.6pt + cvgreen)
    ]
  } else {
    block(above: 1em, below: 0.5em, sticky: true,
      text(fill: cvgreen, weight: "bold", size: 1em, it.body))
  }
}
#show link: set text(fill: cvgreen)
#set page(footer: context [
  #set text(size: 8.5pt, fill: cvmuted)
  Dr. Lyndon B. Duff · Curriculum Vitae · Updated #datetime.today().display("[month repr:long] [year]")
  #h(1fr) #counter(page).display("1 of 1", both: true)
])

#align(center)[
  #text(size: 22pt, weight: "bold", fill: cvgreen)[Dr. Lyndon B. Duff] \
  #v(0.2em)
  #text(size: 11pt)[Senior Laboratory Instructor · Department of Biology · University of Victoria] \
  #v(0.1em)
  #text(size: 10pt, fill: cvmuted)[
    #link("https://drlyndonduff.github.io")[drlyndonduff.github.io] ·
    ORCID #link("https://orcid.org/0000-0001-9939-5417")[0000-0001-9939-5417] ·
    #link("https://scholar.google.com/citations?user=rIDnf2UAAAAJ&hl=en")[Google Scholar]
  ]
]
#v(0.6em)
]]))
      -- The custom header above replaces the default title block
      doc.meta.title = nil
      doc.meta.subtitle = nil
      doc.meta.description = nil
      return doc
    end,
  }
}
