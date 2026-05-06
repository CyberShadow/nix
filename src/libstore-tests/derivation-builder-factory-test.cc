// Test that the portable factory file (src/libstore/build/derivation-builder-factory.cc)
// compiles and links correctly. The value is in proving the factory dispatch wires up,
// not in exercising builder logic (which requires a real store).
//
// Per integration plan section 8b and M1 acceptance criteria.

#include <gtest/gtest.h>

#include "nix/store/build/derivation-builder.hh"

namespace nix {

// Prove that DerivationBuilderDeleter is linked in from the portable factory file.
// deleter(nullptr) must be a no-op per the implementation contract.
TEST(DerivationBuilderFactory, DeleterHandlesNullptr)
{
    DerivationBuilderDeleter deleter;
    deleter(nullptr); // must not crash
}

// Prove that makeDerivationBuilder is declared (compilation) on all platforms.
// The #ifndef _WIN32 guard was removed in M1; this test fails to compile if it
// is accidentally re-introduced.
//
// We do not call the function because constructing DerivationBuilderParams
// requires valid references to a live LocalStore, StorePath, BasicDerivation,
// BuildResult, etc. That is full integration-test territory, not unit-test.
TEST(DerivationBuilderFactory, FactoryDeclarationIsVisible)
{
    // Taking the address proves the symbol is declared + linked.
    auto fn = &makeDerivationBuilder;
    // Function addresses are never null; cast suppresses "comparison is always true" warning.
    EXPECT_NE(reinterpret_cast<void *>(fn), nullptr);
}

} // namespace nix
