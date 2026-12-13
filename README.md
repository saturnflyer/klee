# Klee (kleː)

Find similarities and differences in object APIs by tracking patterns.

See where your objects' methods are following common patterns and where they are not.

## Installation

Install the gem and add to the application's Gemfile by executing:

    $ bundle add klee

If bundler is not being used to manage dependencies, install the gem by executing:

    $ gem install klee

## Usage

### Look for objects inside a class

Run these commands from the application root. Klee reads Ruby source with
Prism. It does not load the application or require a database or an LLM.

```sh
klee mixins
klee host Order
klee fields
```

Each command defaults to `app/models/**/*.rb` and `lib/**/*.rb`. To inspect
a different tree, supply quoted globs, for example
`klee host Store::Order 'src/**/*.rb'`. Include the files that define the
mixins as well as the file that uses them.

- `mixins` lists locally defined modules and their direct consumers, with
  single consumers first. A single consumer is a starting point for review.
- `host` follows literal `include` and `prepend` declarations through local
  modules. It lists candidate groups with their defining owners, source
  locations, internal calls and calls to other methods on the host.
- `fields` looks for arrays of at least three distinct identifier-like strings
  or symbols. It reports lists whose names appear together in a method or
  constant in at least three files. A match can include hash keys, literal
  values and literal parts of interpolated strings. Check the source to see
  whether the matches represent the same concept.

For example, suppose `Order` includes a pricing module.

```ruby
class Order
  include Pricing

  def total(zone, day)
    subtotal + shipping(zone, day)
  end

  def subtotal = 10
end

module Pricing
  def shipping(zone, day) = rate(zone, day) * 2
  def rate(zone, day) = day.sunday? ? zone.weekend : zone.weekday
end
```

`klee host Order` groups `total`, `shipping` and `rate` by the shared
parameters `day` and `zone`. It also shows that `total` calls `subtotal` outside
the group. That dependency is a reason to consider moving just the shipping
calculation into its own object.

The same evidence is available in Ruby.

```ruby
cb = Klee.scan(profile: :rails)
cb.mixin_consumers["Pricing"] # => ["Order"]
order = cb.host("Order")
order.mixins                  # => ["Pricing"]
order.definitions["rate"].owner # => "Pricing"
order.callers_of(:rate)       # => ["shipping"]
order.cross_owner_calls       # => [["total", "shipping"]]

candidate = order.candidates.first
candidate.kind                # => :parameters
candidate.terms               # => ["day", "zone"]
candidate.members.map(&:name) # => ["rate", "shipping", "total"]
candidate.calls               # => [["shipping", "rate"], ["total", "shipping"]]
candidate.dependencies        # => ["subtotal"]

cb.shared_fields(min_files: 2).each do |group|
  p group.names
  group.locations.each { |loc| puts "#{loc.path}:#{loc.line} #{loc.name}" }
end
```

The host report uses two rules. Use `order.candidates(min_methods: 4)` or
`klee host Order --min-methods 4` to raise the default minimum of three.

- **Parameters.** A chain of local calls connects methods declaring at least
  two parameter names in common. The same pair must persist throughout the
  group. Larger groups come first, then groups with fewer local dependencies.
- **State.** Several methods test the same field using `case`, `==`, `!=` or
  `in?`, and at least one method writes it. Klee recognizes direct instance
  variable and setter assignments and literal fields in calls such as
  `update!(status: ...)`. Groups with fewer writers come first.

These are static hints. Counts cover the scanned files only. Host analysis
uses explicit instance method definitions, including private methods, and
matches bare and `self` calls by name. It skips class methods, inherited
superclass methods, generated accessors and unresolved mixins. Dynamic
dispatch and runtime load order can change which method runs. Vocabulary
stopwords and frequency thresholds do not filter structural evidence.

### Sort methods based upon patterns
```ruby
class Something
  # define methods that might match some of the patterns
end

patterns = Klee.patterns do
  prefix("has_")
  prefix("verify_")
  infix("_in_")
  suffix("_value?")
end

gestalt = Klee[Something.new, patterns: patterns]
gestalt.trace(threshold: 6) # threshold for levenshtein distance between unusual method names
puts gestalt.plot
gestalt.trace(threshold: 9) # clear the plot and trace again
puts gestalt.plot
puts gestalt["unusual"] # unusual method names
```

### Find hidden concepts based upon word repetition
```ruby
class Something
  # define methods that have common word parts
end

concept = Klee.object_concepts(Something)

concept[4]
# => { banana: [:banana_berry, :banana_boat, :banana_bunch, :banana_hammock], ... }

concept[3][:address]
# => [:address_informal_name, :address_street, :address_zip]

filtered = Klee.object_concepts(Something, modifiers: %i[fill_in_ hover_over_ _message])
filtered[4] # modifiers stripped before words are counted
```

### Scan a codebase for domain concepts

Discover hidden vocabulary across your entire codebase by analyzing class and method names.

```ruby
codebase = Klee.scan("app/**/*.rb", "lib/**/*.rb")

# See all concepts ranked by frequency
codebase.concepts.rank
# => {
#   "user" => { classes: Set["User", "UserSession"], methods: Set["current_user", "find_user"] },
#   "account" => { classes: Set["Account", "AccountManager"], methods: Set["account_balance"] },
#   ...
# }

# Drill into a specific concept
codebase.concepts[:account]
# => { classes: Set["Account", "AccountManager"], methods: Set["account_balance", "close_account"] }

# Filter noise with ignore list and threshold
codebase = Klee.scan("app/**/*.rb",
                     ignore: %i[new create get set find all],
                     threshold: 3)
```

### Rails profile

Skip views, drop English function words, and get the extract-type read model:

```ruby
cb = Klee.scan(profile: :rails) # app/models/**/*.rb + lib/**/*.rb from cwd

cb.concepts.catalog.first
# => #<data Klee::ConceptIndex::Entry word="intensity" class_count=71 method_count=29 bias=:type>

cb.concepts.gaps
# => { "seconds" => { classes: 0, methods: 95, names: #<Set: {"trailing_rest_seconds", ...}> }, ... }

cb.concepts.units
# => { "seconds" => ["cap_clock_seconds", "trailing_rest_seconds", ...], "minutes" => [...], "kg" => [...] }
```

`catalog` bias is `:type` (class-heavy), `:verb` (`build`/`calculate`/`extract`/…), `:gap` (many methods, almost no classes), or `:mixed`.

Pass explicit globs with the profile to keep the stopwords:

```ruby
Klee.scan("app/models/**/*.rb", profile: :rails, threshold: 4)
```

### Find collaborator clusters

Discover which objects frequently work together across your codebase.

```ruby
codebase = Klee.scan("app/**/*.rb", threshold: 3)

# Pairwise co-occurrence (which objects appear together in files)
codebase.collaborators.pairs
# => { ["account", "user"] => 15, ["session", "user"] => 12, ... }

# Method-level co-occurrence (tighter coupling)
codebase.collaborators.pairs(scope: :method)
# => { ["account", "user"] => 8, ... }

# What collaborates with a specific object
codebase.collaborators.for(:user)
# => { "account" => 15, "session" => 12, "order" => 5 }

# Derived clusters (connected components)
codebase.collaborators.clusters
# => [Set["user", "account", "session"], Set["order", "payment", "invoice"]]
```

### MCP Server for Claude Code

Expose klee's vocabulary analysis to Claude Code or other MCP clients.

```bash
# Install the mcp gem (optional dependency)
gem install mcp

# Run the server
klee-mcp
```

Configure Claude Code in `~/.claude.json`:

```json
{
  "mcpServers": {
    "klee": {
      "command": "klee-mcp"
    }
  }
}
```

Available tools:
- `discover_vocabulary` - Extract domain language from a codebase
- `find_concept_clusters` - Identify groups of related concepts
- `explore_concept` - Deep-dive into a specific concept
- `find_collaborators` - Find objects that work together
- `check_naming_consistency` - Detect naming pattern deviations
- `codebase_summary` - High-level vocabulary overview

## Development

After checking out the repo, run `bin/setup` to install dependencies. Then, run `rake test` to run the tests. You can also run `bin/console` for an interactive prompt that will allow you to experiment.

To install this gem onto your local machine, run `bundle exec rake install`. To release a new version, update the version number in `version.rb`, and then run `bundle exec rake release`, which will create a git tag for the version, push git commits and the created tag, and push the `.gem` file to [rubygems.org](https://rubygems.org).

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/saturnflyer/klee. This project is intended to be a safe, welcoming space for collaboration, and contributors are expected to adhere to the [code of conduct](https://github.com/saturnflyer/klee/blob/main/CODE_OF_CONDUCT.md).

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

## Code of Conduct

Everyone interacting in the Klee project's codebases, issue trackers, chat rooms and mailing lists is expected to follow the [code of conduct](https://github.com/saturnflyer/klee/blob/main/CODE_OF_CONDUCT.md).
