package api

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

// Preserve all v1 fields (including nulls and int64 history numbers) for JSON clients.
type Record map[string]any

func (r Record) String(key string) string { s, _ := r[key].(string); return s }
func (r Record) Object(key string) Record { v, _ := r[key].(map[string]any); return v }
func (r Record) Rows(key string) []Record {
	values, _ := r[key].([]any)
	rows := make([]Record, 0, len(values))
	for _, v := range values {
		if obj, ok := v.(map[string]any); ok {
			rows = append(rows, obj)
		}
	}
	return rows
}

type Pagination struct {
	Limit  int
	Cursor string
	All    bool
}

type Page struct {
	Data       []Record `json:"data"`
	NextCursor *string  `json:"next_cursor"`
	DatasetID  string   `json:"dataset_id"`
}

func (c *Client) check(dataset string) error {
	if dataset == "" {
		return invalidResponse()
	}
	if dataset != c.Context.DatasetID {
		c.invalidate()
		return Failure(7, "stale_dataset", "The Codaset dataset changed.")
	}
	return nil
}

func (c *Client) list(ctx context.Context, path string, q url.Values, p Pagination) (Page, error) {
	if p.Limit != 0 {
		q.Set("limit", strconv.Itoa(p.Limit))
	}
	if p.Cursor != "" {
		q.Set("cursor", p.Cursor)
	}
	seen := map[string]bool{p.Cursor: true}
	var all Page
	for {
		var page Page
		if err := c.get(ctx, path, q, &page); err != nil {
			return Page{}, err
		}
		if err := c.check(page.DatasetID); err != nil {
			return Page{}, err
		}
		if page.Data == nil || (p.Limit > 0 && len(page.Data) > p.Limit) {
			return Page{}, invalidResponse()
		}
		if all.Data == nil {
			all = page
		} else {
			all.Data = append(all.Data, page.Data...)
			all.NextCursor = page.NextCursor
		}
		if !p.All || page.NextCursor == nil {
			return all, nil
		}
		cursor := *page.NextCursor
		if seen[cursor] {
			return Page{}, invalidResponse()
		}
		seen[cursor] = true
		q.Set("cursor", cursor)
	}
}

func (c *Client) Cards(ctx context.Context, filters url.Values, p Pagination) (Page, error) {
	q := url.Values{}
	for k, v := range filters {
		q[k] = v
	}
	return c.list(ctx, "cards", q, p)
}

var uuid = regexp.MustCompile(`(?i)^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$`)

func IsUUID(value string) bool { return uuid.MatchString(value) }

func (c *Client) Directory(ctx context.Context, resource, org string, p Pagination) (Page, error) {
	q := url.Values{}
	switch resource {
	case "members":
		if !uuid.MatchString(org) {
			return Page{}, Invalid("Specify an organisation with --org.")
		}
		resource = "organisations/" + org + "/members"
	case "projects", "workflows":
		if org != "" {
			q.Set("organisation_id", org)
		}
	case "organisations":
	default:
		return Page{}, Invalid("Unknown directory.")
	}
	return c.list(ctx, resource, q, p)
}

func (c *Client) Lookup(ctx context.Context, resource, value, org string) (Record, error) {
	page, err := c.Directory(ctx, resource, org, Pagination{Limit: 100, All: true})
	if err != nil {
		return nil, err
	}
	if resource == "members" {
		return matchMember(page.Data, value)
	}
	return Match(page.Data, value, resource)
}

// Person names are unique: an email for an account, or "handle (GitHub)", "handle (GitHub bot)"
// or "handle (Shortcut)" for an imported contributor. Prefer the exact name, then a unique login,
// which is the part before " (" or "@". Several logins are ambiguous, as one handle can be a
// person, a bot and a Shortcut user at once.
func matchMember(members []Record, value string) (Record, error) {
	row, err := Match(members, value, "members")
	if err == nil || IsUUID(value) {
		return row, err
	}
	if failure, ok := err.(*Error); !ok || failure.Code != "not_found" {
		return nil, err
	}
	var logins []Record
	for _, member := range members {
		name := member.String("name")
		login, _, ok := strings.Cut(name, " (")
		if !ok {
			login, _, _ = strings.Cut(name, "@")
		}
		if login != "" && strings.EqualFold(login, value) {
			logins = append(logins, member)
		}
	}
	if len(logins) == 0 {
		return nil, err
	}
	return Match(logins, "", "members")
}

// Match accepts a UUID, a name or a workflow label. Omitting a choice is safe only with a single
// destination. A UUID wins even over an identical name.
func Match(items []Record, value, what string) (Record, error) {
	var found Record
	var matches []string
	for _, item := range items {
		id, name, label := item.String("id"), item.String("name"), item.String("label")
		if value != "" && strings.EqualFold(id, value) {
			return item, nil
		}
		if value == "" || strings.EqualFold(name, value) || strings.EqualFold(label, value) {
			if label != "" {
				name = label
			}
			matches = append(matches, name+" ("+id+")")
			found = item
		}
	}
	switch len(matches) {
	case 0:
		return nil, Failure(4, "not_found", "No matching choice for "+what+".")
	case 1:
		return found, nil
	default:
		return nil, Failure(2, "ambiguous", "Choose "+what+" by UUID: "+strings.Join(matches, ", ")+".")
	}
}

func (c *Client) ID(ctx context.Context, resource, value, org string) (string, error) {
	if value == "" || IsUUID(value) {
		return value, nil
	}
	item, err := c.Lookup(ctx, resource, value, org)
	if err != nil {
		return "", err
	}
	return item.String("id"), nil
}

var number = regexp.MustCompile(`^#?[0-9]+$`)

func (c *Client) Resolve(ctx context.Context, ref string, repo Repository) (string, error) {
	return c.ResolvePage(ctx, ref, repo, Pagination{})
}

// ResolvePage lets an interactive reader browse ambiguous candidates. A continuation cannot
// identify a unique target, even if there is just one match left.
func (c *Client) ResolvePage(ctx context.Context, ref string, repo Repository, p Pagination) (string, error) {
	if uuid.MatchString(ref) {
		if p.Cursor != "" {
			return "", Invalid("Use a candidate cursor only with an ambiguous reference.")
		}
		return ref, nil
	}
	if number.MatchString(ref) {
		if repo.Provider != "github" {
			return "", Failure(2, "ambiguous", "Use a card number, owner/repo#number or a Codaset UUID without a GitHub repository.")
		}
		ref = repo.Name + "#" + strings.TrimPrefix(ref, "#")
	}
	page, err := c.list(ctx, "cards/resolve", url.Values{"ref": {ref}}, p)
	if err != nil {
		return "", err
	}
	if len(page.Data) == 0 && page.NextCursor == nil {
		return "", Failure(4, "not_found", "No matching card.")
	}
	if len(page.Data) != 1 || page.NextCursor != nil || p.Cursor != "" {
		// Two organisations can use the same card number, so only a UUID is sure to name one card.
		failure := Failure(2, "ambiguous", "Multiple cards match. Use the UUID of the one you mean.")
		failure.Candidates = &page
		return "", failure
	}
	id := page.Data[0].String("id")
	if !uuid.MatchString(id) {
		return "", invalidResponse()
	}
	return id, nil
}

func (c *Client) Detail(ctx context.Context, resource, id string) (Record, error) {
	if (resource != "cards" && resource != "workflows") || !uuid.MatchString(id) {
		return nil, Invalid("Specify a card or workflow UUID.")
	}
	var detail struct {
		DatasetID string `json:"dataset_id"`
		Data      Record `json:"data"`
	}
	if err := c.get(ctx, resource+"/"+id, nil, &detail); err != nil {
		return nil, err
	}
	if err := c.check(detail.DatasetID); err != nil {
		return nil, err
	}
	if !strings.EqualFold(detail.Data.String("id"), id) {
		return nil, invalidResponse()
	}
	return detail.Data, nil
}

// Linked lists the cards linked to a card: its children, blockers, blocked-cards or related.
func (c *Client) Linked(ctx context.Context, id, section string, p Pagination) (Page, error) {
	if !uuid.MatchString(id) || !slices.Contains([]string{"children", "blockers", "blocked-cards", "related"}, section) {
		return Page{}, Invalid("Specify a card UUID and children, blockers, blocked-cards or related.")
	}
	return c.list(ctx, "cards/"+id+"/"+section, url.Values{}, p)
}

// NextChild finds the first child that could be taken now. It is a read, sent as a POST only
// because the request does not fit a query, so it has no idempotency key and is never journalled.
func (c *Client) NextChild(ctx context.Context, id string, eligible any) (Record, error) {
	if !uuid.MatchString(id) {
		return nil, Invalid("Specify a card UUID.")
	}
	body, err := json.Marshal(Record{"dataset_id": c.Context.DatasetID, "eligible": eligible})
	if err != nil {
		return nil, Invalid("Invalid eligible statuses.")
	}
	var found Record
	if err := c.request(ctx, http.MethodPost, "cards/"+id+"/next-child", nil, "", body, &found); err != nil {
		return nil, err
	}
	if err := c.check(found.String("dataset_id")); err != nil {
		return nil, err
	}
	if data, ok := found["data"]; !ok || data != nil && !uuid.MatchString(found.Object("data").String("id")) {
		return nil, invalidResponse()
	}
	return found, nil
}

func (c *Client) Discussion(ctx context.Context, id, section string, p Pagination) (Page, error) {
	if !uuid.MatchString(id) || (section != "comments" && section != "activity") {
		return Page{}, Invalid("Specify a card UUID and comments or activity.")
	}
	return c.list(ctx, "cards/"+id+"/"+section, url.Values{}, p)
}
