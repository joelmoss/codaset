package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"slices"
	"strings"
	"unicode/utf8"

	"github.com/joelmoss/codaset/cli/internal/api"
)

type cardRef struct {
	repoInput
	Ref             string `json:"ref" jsonschema:"Card number (CODA-12), UUID, owner/repo#42, repo#42, sc-1042, URL or a bare number with a GitHub repo"`
	CandidateCursor string `json:"candidate_cursor,omitempty" jsonschema:"Continue ambiguous reference candidates without selecting a card"`
}

type refInput struct {
	cardRef
	pageInput
}

type cardInput struct {
	refInput
	TextOffset  int            `json:"text_offset,omitempty" jsonschema:"Continue every long field at this character offset on the same page. Prefer text_offsets."`
	TextOffsets map[string]int `json:"text_offsets,omitempty" jsonschema:"Continue single fields on the same page: pass next_text_offsets, keyed by title, description or comment id. Overrides text_offset for those keys."`
}

// offset reports whether the offset was chosen for this field alone. The shared
// text_offset continues only fields long enough to have been cut.
func (in cardInput) offset(key string) (int, bool) {
	if offset, ok := in.TextOffsets[key]; ok {
		return offset, true
	}
	return in.TextOffset, false
}

const (
	textChunk   = 8192 // characters of one field per structured result
	textExcerpt = 2000 // characters of one field in the text fallback
)

// continueCard is for a tool that returns a card but takes no text offsets.
const continueCard = "Call get_card with ref set to id and text_offsets set to next_text_offsets."

// Keep large imports readable without splitting UTF-8 or consuming an entire
// discussion in the text fallback. The API cursor still identifies the page. Each
// field continues on its own: a card keys offsets by field and a comment by its id.
func boundText(row api.Record, field string, offset int, own bool) {
	value, ok := row[field].(string)
	if !ok || utf8.RuneCountInString(value) <= textChunk && (!own || offset <= 0) {
		return
	}
	key := textKey(row, field)
	runes := []rune(value)
	offset = min(max(offset, 0), len(runes))
	end := offset + min(textChunk, len(runes)-offset)
	row[field] = string(runes[offset:end])
	// Report a shared offset only while every continued field starts at the same one.
	if shared, ok := row["text_offset"]; !ok && len(offsets(row, "text_offsets")) == 0 {
		row["text_offset"] = offset
	} else if ok && shared != offset {
		delete(row, "text_offset")
	}
	offsets(row, "text_offsets")[key] = offset
	if end < len(runes) {
		row["truncated"] = true
		offsets(row, "next_text_offsets")[key] = end
		// The shared offset continues every field, so it must not skip any of them.
		if shared, ok := row["next_text_offset"].(int); !ok || end < shared {
			row["next_text_offset"] = end
		}
		row["next"] = "Repeat the same request and page with text_offsets set to next_text_offsets."
	}
	// Fields that started at different offsets have no shared continuation: applying
	// one would move some of them past text they haven't read or back over text they have.
	if _, ok := row["text_offset"]; !ok {
		delete(row, "next_text_offset")
	}
}

func textKey(row api.Record, field string) string {
	if field == "body" {
		return row.String("id")
	}
	return field
}

// excerpt quotes at most textExcerpt characters of a bounded field and returns the
// offset that continues it, or 0 when the field ends here. It shares boundText's offsets.
func excerpt(row api.Record, field string) (string, int) {
	key := textKey(row, field)
	runes := []rune(row.String(field))
	start := 0
	if applied, ok := row["text_offsets"].(map[string]int); ok {
		start = applied[key]
	}
	if len(runes) > textExcerpt {
		return fmt.Sprintf("%q… [truncated]", string(runes[:textExcerpt])), start + textExcerpt
	}
	next, _ := row["next_text_offsets"].(map[string]int)
	if next[key] > 0 {
		return fmt.Sprintf("%q… [truncated]", string(runes)), next[key]
	}
	return fmt.Sprintf("%q", string(runes)), 0
}

func offsets(row api.Record, name string) map[string]int {
	m, ok := row[name].(map[string]int)
	if !ok {
		m = map[string]int{}
		row[name] = m
	}
	return m
}

func discussion(ctx context.Context, c *api.Client, id, section string, in cardInput) (api.Page, error) {
	page, err := c.Discussion(ctx, id, section, in.pagination(20))
	if section == "comments" {
		for _, comment := range page.Data {
			offset, own := in.offset(comment.String("id"))
			boundText(comment, "body", offset, own)
		}
	}
	return page, err
}

type detailInput struct {
	cardInput
	Include []string `json:"include,omitempty" jsonschema:"Optional sections. Pass cursor with only the section to continue."`
}

func (s *mcpServer) resolve(ctx context.Context, c *api.Client, in cardRef) (string, error) {
	repo, err := s.repository(ctx, in.Repo)
	if err != nil {
		return "", err
	}
	return c.ResolvePage(ctx, in.Ref, repo, api.Pagination{Limit: 10, Cursor: in.CandidateCursor})
}

func (s *mcpServer) getCard(ctx context.Context, c *api.Client, in detailInput) (toolOutput, error) {
	if in.Cursor != "" && len(in.Include) != 1 {
		return toolOutput{}, api.Invalid("Continue one included section at a time.")
	}
	id, err := s.resolve(ctx, c, in.cardRef)
	if err != nil {
		return toolOutput{}, err
	}
	card, err := c.Detail(ctx, "cards", id)
	if err != nil {
		return toolOutput{}, err
	}
	for _, field := range []string{"description", "title"} {
		offset, own := in.offset(field)
		boundText(card, field, offset, own)
	}
	text := cardText(c, card)
	// While another field continues, a long field that finished stays at its end, so following
	// next_text_offsets does not restart it. The text fallback, already built, names only cuts.
	if next, ok := card["next_text_offsets"].(map[string]int); ok {
		for field, start := range offsets(card, "text_offsets") {
			if _, cut := next[field]; !cut {
				next[field] = start + utf8.RuneCountInString(card.String(field))
			}
		}
	}
	moves := slices.Contains(in.Include, "moves")
	for _, section := range []string{"comments", "activity"} {
		include := slices.Contains(in.Include, section)
		if !include && !(section == "activity" && moves) {
			continue
		}
		page, err := discussion(ctx, c, id, section, in.cardInput)
		if err != nil {
			return toolOutput{}, err
		}
		if include {
			data := pageData(c, "list_"+section, page)
			if section == "comments" {
				data["total"] = card["comment_count"]
			}
			card[section] = data
		}
		if section == "activity" && moves {
			// v1 paginates the combined timeline. Keep its cursor even on a page
			// without transitions rather than scanning an unbounded history.
			moved := page
			moved.Data = slices.DeleteFunc(slices.Clone(page.Data), func(row api.Record) bool { return row.String("action") != "move" })
			data := pageData(c, "get_card", moved)
			if page.NextCursor != nil {
				data["next"] = "Call get_card with the same ref, include [\"moves\"] and cursor set to next_cursor."
			}
			card["moves"] = data
		}
		if include {
			// Discussion is imported text: the text fallback names it but leaves it to list_comments.
			text += fmt.Sprintf("\n%s: %d on this page, not shown here. Call list_%s with ref %s to read them.", section, len(page.Data), section, id)
		}
		if page.NextCursor != nil {
			text += "\nMore " + section + ": list_" + section + " with ref " + id + " and cursor " + *page.NextCursor
		}
	}
	return toolOutput{detailData(c, card), text}, nil
}

type cardsInput struct {
	pageInput
	repoInput
	cardFilters
}

type listInput struct {
	cardsInput
	View string `json:"view,omitempty"`
}

type searchInput struct {
	cardsInput
	Query string `json:"query" jsonschema:"Text, card number or reference to search for"`
}

func (s *mcpServer) listCards(ctx context.Context, c *api.Client, in listInput) (toolOutput, error) {
	q := url.Values{}
	if in.View != "" {
		q.Set("view", in.View)
	}
	return s.cardsPage(ctx, c, in.cardsInput, q, "list_cards")
}

func (s *mcpServer) searchCards(ctx context.Context, c *api.Client, in searchInput) (toolOutput, error) {
	return s.cardsPage(ctx, c, in.cardsInput, url.Values{"search": {in.Query}}, "search_cards")
}

func (s *mcpServer) cardsPage(ctx context.Context, c *api.Client, in cardsInput, q url.Values, tool string) (toolOutput, error) {
	var repo api.Repository
	var err error
	if tool == "list_cards" || in.Repo != "" {
		repo, err = s.repository(ctx, in.Repo)
		if err != nil {
			return toolOutput{}, err
		}
	}
	if err := in.apply(ctx, c, q, repo); err != nil {
		return toolOutput{}, err
	}
	page, err := c.Cards(ctx, q, in.pagination(10))
	if err != nil {
		return toolOutput{}, err
	}
	return cardsOutput(pageData(c, tool, page), page), nil
}

func (s *mcpServer) listLinked(ctx context.Context, c *api.Client, tool, section string, in refInput) (toolOutput, error) {
	id, err := s.resolve(ctx, c, in.cardRef)
	if err != nil {
		return toolOutput{}, err
	}
	page, err := c.Linked(ctx, id, section, in.pagination(10))
	if err != nil {
		return toolOutput{}, err
	}
	data := pageData(c, tool, page)
	if page.NextCursor != nil {
		data["next"] = "Call " + tool + " again with ref " + id + " and cursor set to next_cursor."
	}
	return cardsOutput(data, page), nil
}

type nextInput struct {
	cardRef
	Eligible any `json:"eligible"`
}

func (s *mcpServer) findNextChild(ctx context.Context, c *api.Client, in nextInput) (toolOutput, error) {
	id, err := s.resolve(ctx, c, in.cardRef)
	if err != nil {
		return toolOutput{}, err
	}
	lowerIDs(in.Eligible)
	found, err := nextChild(ctx, c, id, in.Eligible)
	if err != nil {
		return toolOutput{}, err
	}
	var title, text string
	if card := found.Object("data"); card != nil {
		title = clip(card.String("title"), 240)
		for _, field := range []string{"description", "title"} {
			boundText(card, field, 0, false)
		}
		if card["truncated"] == true {
			// This tool takes no offsets, and a later call can find another card.
			card["next"] = continueCard
		}
		text = cardText(c, card)
	}
	return toolOutput{found, nextChildText(found, title, text)}, nil
}

func cardsOutput(data api.Record, page api.Page) toolOutput {
	for _, row := range page.Data {
		boundSummaryTitle(row)
	}
	return pageResult(data, page, func(row api.Record) string { return row.String("id") + "  " + summary(row) }, 180)
}

// The text fallback carries every server field a write needs, and marks what it shortens.
func cardText(c *api.Client, card api.Record) string {
	var b strings.Builder
	id := card.String("id")
	header := api.Record{}
	for key, value := range card {
		if key != "title" {
			header[key] = value
		}
	}
	fmt.Fprintf(&b, "Codaset: %s\nID: %s · Dataset: %s · History: %v · Comments: %v",
		clip(summary(header), 240), id, c.Context.DatasetID, card["history_seq"], card["comment_count"])
	if number := card.String("number"); number != "" {
		b.WriteString("\nNumber: " + number)
	}
	for _, key := range []string{"organisation_id", "project_id", "workflow_id", "status_id", "assignee_id"} {
		if value := card.String(key); value != "" {
			fmt.Fprintf(&b, "\n%s: %s", key, value)
		}
	}
	if parent := card.String("parent_id"); parent != "" {
		title := clip(card.String("parent"), 240)
		if number := card.String("parent_number"); number != "" {
			fmt.Fprintf(&b, "\nParent: %s %s (%s)", number, title, parent)
		} else {
			fmt.Fprintf(&b, "\nParent: %s  %s", title, parent)
		}
	}
	if closed := progress(card); closed != "" {
		fmt.Fprintf(&b, "\nChildren: %s. Call list_children with ref %s to read them.", closed, id)
	}
	if open := blockers(card); open != "" {
		fmt.Fprintf(&b, "\nBlocked by: %s. Call list_blockers with ref %s to read them.", open, id)
	}
	if waiting := cardCount(blockedCount(card)); waiting != "" {
		fmt.Fprintf(&b, "\nBlocks: %s. Call list_blocked_cards with ref %s to read them.", waiting, id)
	}
	if related := cardCount(relatedCount(card)); related != "" {
		fmt.Fprintf(&b, "\nRelated: %s. Call list_related with ref %s to read them.", related, id)
	}
	textField(&b, card, "title", "Title", "get_card with ref "+id)
	b.WriteString("\nActions:")
	actions := card.Rows("actions")
	if len(actions) == 0 {
		b.WriteString(" none")
	}
	for _, action := range actions {
		fmt.Fprintf(&b, "\n  %s", action.String("verb"))
		for _, key := range []string{"status", "status_id"} {
			if value := action.String(key); value != "" {
				b.WriteString(" " + clip(value, 120))
			}
		}
		switch {
		case action["current"] == true:
			b.WriteString(" (current)")
		case action["allowed"] == true:
			b.WriteString(" · allowed")
			if action["needs_confirmation"] == true {
				b.WriteString(" · needs a person to confirm")
			}
		default:
			b.WriteString(" · blocked")
			if message := action.Object("refusal").String("message"); message != "" {
				b.WriteString(": " + clip(message, 240))
			}
		}
		for _, warning := range action.Rows("warnings") {
			b.WriteString(" · warning: " + clip(warning.String("message"), 240))
		}
	}
	if _, ok := card["description"].(string); !ok {
		b.WriteString("\nDescription: none")
		return b.String()
	}
	textField(&b, card, "description", "Description", "get_card with ref "+id)
	return b.String()
}

// textField writes one bounded field and, if it was cut, the request that continues it.
func textField(b *strings.Builder, row api.Record, field, label, request string) {
	text, next := excerpt(row, field)
	fmt.Fprintf(b, "\n%s: %s", label, text)
	if next > 0 {
		key, _ := json.Marshal(textKey(row, field))
		fmt.Fprintf(b, "\n%s continues at character %d. Call %s and text_offsets {%s: %d}.", label, next, request, key, next)
	}
}

// eventText shows a comment body in chunks a text-only client can continue.
func eventText(ref string) func(api.Record) string {
	return func(row api.Record) string {
		if _, ok := row["body"]; !ok {
			return clip(event(row), textExcerpt)
		}
		var b strings.Builder
		b.WriteString(clip(row.String("created_at")+"  "+row.Object("author").String("name")+"  "+row.String("id"), 240))
		textField(&b, row, "body", "Comment "+row.String("id"), "list_comments with ref "+ref+", the same cursor and limit")
		return b.String()
	}
}

// clip quotes a value for the text fallback and marks any shortening explicitly.
func clip(value string, size int) string {
	if utf8.RuneCountInString(value) <= size {
		return fmt.Sprintf("%q", value)
	}
	return fmt.Sprintf("%q… [truncated]", string([]rune(value)[:size]))
}

func boundSummaryTitle(row api.Record) {
	if utf8.RuneCountInString(row.String("title")) > 512 {
		row["title"] = fmt.Sprintf("%.512s", row.String("title"))
		row["truncated"] = true
		row["next"] = "Call get_card with ref set to this id for the full title."
	}
}
