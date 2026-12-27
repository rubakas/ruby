# frozen_string_literal: false
require 'test/unit'

# A rest parameter that the body only passes on is in an array that later frames use again.
# None of this may be visible.
class TestRestInFrame < Test::Unit::TestCase
  def all(*a) = a
  def ignore(*) = nil
  def reuse(*args) = ignore(*args)

  # Has other frames use the arrays of the frames that are gone
  def churn
    5.times { |i| reuse(:x, i); [i].each { |*a| reuse(*a, :y) }; tap { reuse(:z) } }
  end

  LISTS = [[], [1], [1, 2], [*1..6], [*1..7], [*1..50]]

  def assert_kept
    LISTS.each do |list|
      result = yield(list)
      churn
      result = result.call if Proc === result
      assert_equal(list, result)
    end
  end

  def pass(*args) = all(*args)
  def twice(*args) = (all(*args); churn; all(*args))
  def nested(*args) = pass(*args)

  def test_pass
    assert_kept { |list| pass(*list) }
    assert_kept { |list| twice(*list) }
    assert_kept { |list| nested(*list) }
    assert_kept { |list| ->(*args) { all(*args) }.call(*list) }
  end

  def with_binding(*args) = (all(*args); binding)
  def with_eval(*args) = (all(*args); eval("args"))
  def with_eval_in_block(*args) = 1.times.map { eval("args") }.first
  def with_proc(*args) = proc { all(*args) }
  def with_nested_proc(*args) = proc { proc { all(*args) }.call }
  def with_anonymous(*) = proc { all(*) }
  def with_forwarding(...) = proc { all(...) }
  def to_anonymous(*args) = with_anonymous(*args)
  def to_forwarding(*args) = with_forwarding(*args)
  def with_method(*args) = define_singleton_method(:m) { all(*args) }

  def test_capture
    assert_kept { |list| b = with_binding(*list); proc { b.local_variable_get(:args) } }
    assert_kept { |list| with_eval(*list) }
    assert_kept { |list| with_eval_in_block(*list) }
    assert_kept { |list| with_proc(*list) }
    assert_kept { |list| with_nested_proc(*list) }
    assert_kept { |list| with_anonymous(*list) }
    assert_kept { |list| with_forwarding(*list) }
    assert_kept { |list| to_anonymous(*list) }
    assert_kept { |list| to_forwarding(*list) }
    assert_kept { |list| with_method(*list); proc { m } }
  end

  def modified_by_eval(*args) = (eval("args << :more"); all(*args))

  def test_modified_by_eval
    LISTS.each { |list| assert_equal(list + [:more], modified_by_eval(*list)) }
    assert_equal([1], pass(1))
  end

  def test_tracepoint_binding
    bindings = []
    TracePoint.new(:call) { |tp| bindings << tp.binding if tp.method_id == :reuse }.enable do
      reuse(1, 2)
      reuse(3)
    end
    churn
    assert_equal([[1, 2], [3]], bindings.map { |b| b.local_variable_get(:args) })
  end

  def with_fiber(*args) = Fiber.new { Fiber.yield(all(*args)); all(*args) }

  def test_fiber
    LISTS.each do |list|
      fiber = with_fiber(*list)
      assert_equal(list, fiber.resume)
      churn
      assert_equal(list, fiber.resume)
    end
  end

  def with_rescue(*args)
    raise "x"
  rescue
    churn
    all(*args)
  end

  def deep(n, *args) = n == 0 ? all(*args) : deep(n - 1, *args)
  def recursive(n, *args) = n == 0 ? [] : recursive(n - 1, *args, n) + all(*args)

  def test_frames
    assert_kept { |list| with_rescue(*list) }
    assert_kept { |list| deep(200, *list) }
    assert_equal([3, 2, 3], recursive(3))
  end

  def all_kw(*a, **o) = o
  def ignore_kw(*, **) = nil
  def reuse_kw(**opts) = ignore_kw(**opts)
  def churn_kw = 5.times { |i| reuse_kw(x: i, y: i); reuse_kw; tap { reuse_kw(z: i) } }

  HASHES = [{}, {a: 1}, {a: 1, b: [2]}, {"s" => 1, a: 2},
            8.times.to_h { |i| [:"k#{i}", i] }, 9.times.to_h { |i| [:"k#{i}", i] }]

  def assert_kept_kw
    HASHES.each do |hash|
      result = yield(hash)
      churn_kw
      result = result.call if Proc === result
      assert_equal(hash, result)
      assert_not_same(hash, result)
    end
  end

  def pass_kw(**opts) = all_kw(**opts)
  def nested_kw(**opts) = pass_kw(**opts)
  def merged_kw(**opts) = all_kw(**opts, **opts)
  def optional_kw(key: 1, **opts) = all_kw(**opts)
  def binding_kw(**opts) = binding
  def eval_kw(**opts) = eval("opts")
  def proc_kw(**opts) = proc { all_kw(**opts) }
  def anonymous_kw(**) = proc { all_kw(**) }
  def forwarding_kw(...) = proc { all_kw(...) }
  def to_anonymous_kw(**opts) = anonymous_kw(**opts)
  def to_forwarding_kw(**opts) = forwarding_kw(**opts)

  def test_keywords
    assert_kept_kw { |hash| pass_kw(**hash) }
    assert_kept_kw { |hash| nested_kw(**hash) }
    assert_kept_kw { |hash| merged_kw(**hash) }
    assert_kept_kw { |hash| optional_kw(**hash) }
    assert_kept_kw { |hash| optional_kw(key: 2, **hash) }
    assert_kept_kw { |hash| b = binding_kw(**hash); proc { b.local_variable_get(:opts) } }
    assert_kept_kw { |hash| eval_kw(**hash) }
    assert_kept_kw { |hash| proc_kw(**hash) }
    assert_kept_kw { |hash| anonymous_kw(**hash) }
    assert_kept_kw { |hash| forwarding_kw(**hash) }
    assert_kept_kw { |hash| to_anonymous_kw(**hash) }
    assert_kept_kw { |hash| to_forwarding_kw(**hash) }
  end

  class Base
    def all(*a, **o) = [a, o]
    def rest(*a) = a
    def later(*a, **o) = proc { [a, o] }
  end

  # These have the arguments in the frame instead of an array, and get them from ones that
  # have an array that is used again
  class Forward < Base
    def all(*, **) = super
    def rest(*) = super
    def later(*, **) = proc { super }
    def rest_later(*) = proc { method(:rest).super_method.call(*) }
    def rest_eval(*) = (super() if false; eval("[*]"))
    def from_args(*args) = rest(*args)
    def from_opts(*args, **opts) = all(*args, **opts)
    def later_from_opts(*args, **opts) = later(*args, **opts)
    def rest_later_from_args(*args) = rest_later(*args)
    def eval_from_args(*args) = rest_eval(*args)
    def keywords_as_hash(**opts) = rest(**opts)
  end

  def test_with_forwarded_super
    object = Forward.new
    assert_kept { |list| object.from_args(*list) }
    assert_kept { |list| object.rest_later_from_args(*list) }
    assert_kept { |list| object.eval_from_args(*list) }
    assert_kept { |list| object.from_opts(*list).first }
    assert_kept { |list| result = object.later_from_opts(*list); proc { result.call.call.first } }
    assert_kept_kw { |hash| object.from_opts(1, **hash).last }
    assert_kept_kw { |hash| result = object.later_from_opts(1, **hash); proc { result.call.call.last } }
    assert_equal([{a: 1}], object.keywords_as_hash(a: 1))
    assert_equal([], object.keywords_as_hash)
  end

  def changed_source_kw(hash, **opts) = (hash[:late] = 1; all_kw(**opts))
  def same_kw(**opts) = eval("opts").equal?(eval("opts"))
  def eval_nil_kw(**opts) = (eval("opts = nil"); eval("opts"))
  def assigned_kw(**opts) = (opts = nil; opts.inspect)

  def test_keywords_identity
    hash = {a: 1}
    assert_equal({a: 1}, changed_source_kw(hash, **hash))
    assert_same(true, same_kw)
    assert_same(true, same_kw(a: 1))
    assert_nil(eval_nil_kw)
    assert_nil(eval_nil_kw(a: 1))
    assert_equal("nil", assigned_kw)
  end

  def test_keywords_binary
    iseq = RubyVM::InstructionSequence.compile("->(*args, **opts) { proc { [args, opts] } }; ->(**opts) { binding }")
    binding = RubyVM::InstructionSequence.load_from_binary(iseq.to_binary).eval.call
    assert_equal({}, binding.local_variable_get(:opts))
  end

  def test_gc_stress
    EnvUtil.under_gc_stress do
      3.times { |i| assert_equal(["#{i}", [i]], pass("#{i}", [i])) }
      assert_equal(["a"], with_proc("a").call)
      3.times { |i| assert_equal({a: "#{i}"}, pass_kw(a: "#{i}")) }
      assert_equal({a: "b"}, proc_kw(a: "b").call)
    end
  end

  def test_not_in_object_space
    marker = Object.new
    seen = nil
    define_singleton_method(:look) { |*| seen = ObjectSpace.each_object(Array).count { |a| a.size == 1 && a[0].equal?(marker) } }
    define_singleton_method(:hold) { |*args| look(*args) }
    hold(marker)
    assert_equal(0, seen)
  end
end
