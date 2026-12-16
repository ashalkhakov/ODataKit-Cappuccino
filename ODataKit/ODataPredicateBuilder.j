/*
 * ODataPredicateBuilder.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataPredicateBuilder.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// OData expressions as Core Data predicates.
//
// The service's half of ODataPredicateTranslator, and anyone's who holds a
// parsed $filter or $orderby (ODataExpression.j): it becomes a CPPredicate
// or sort descriptors over an entity's key paths. Everything is built from
// CPComparisonPredicate, CPCompoundPredicate and CPExpression objects, and
// request text is never formatted into a predicate string.
//
// Literals are typed by what they are compared with: 2018-02-11 against a
// Date attribute is a CPDate, 'x' against a UUID attribute a CPUUID, by
// the mapper's value coder. A name that is not a property of the entity is
// a 400; an expression that has no predicate form is a 501. Both come back
// as ODataServiceErrorDomain errors (ODataError.j).
//
// PORT: ODataService, which this is the half of, is not translated: an
// OData service answers requests from a store it reads at once, and here
// nothing waits. The builder is: it is pure, and a page that holds a
// $filter (a saved one, one a user typed) reads it with this.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataError.j"
@import "ODataValue.j"
@import "ODataGeographyPoint.j"
@import "OISValuesExpression.j"
@import "ODataExpression.j"
@import "ODataApply.j"
@import "ODataRegex.j"
@import "ODataSchema.j"
@import "ODataPropertyMapper.j"

var OISTermValue = 0,       // a scalar: an attribute's value, a count, a computed value
    OISTermEntity = 1,      // one object: $it, a lambda's variable, a to-one relationship
    OISTermCollection = 2,  // a to-many relationship, or an attribute's collection of values
    OISTermLiteral = 3;     // a literal, typed once it is known what it meets

// What an expression stands for, on the way to a CPExpression.
@implementation OISTerm : CPObject
{
    int                    _kind @accessors(property=kind);
    // a lambda's, generated; nil: $it
    CPString               _variable @accessors(copy, property=variable);
    // from the variable (or $it); nil: itself
    CPString               _keyPath @accessors(copy, property=keyPath);
    // a computed value's
    CPExpression           _expression @accessors(property=expression);
    // types what it meets
    CPAttributeDescription _attribute @accessors(property=attribute);
    CPEntityDescription    _entity @accessors(property=entity);
    // A collection of values (an attribute holding an array: Collection(Edm.String))
    // and each of its elements: the elements' type, which types what one meets.
    CPString               _elementTypeName @accessors(copy, property=elementTypeName);
    // for messages
    CPString               _wireName @accessors(copy, property=wireName);
    ODataExpression        _literal @accessors(property=literal);
    // tolower or toupper around `inner`
    CPString               _caseFunction @accessors(copy, property=caseFunction);
    // year, date, floor, ceiling or round around `inner`: compared with a
    // literal, a range of `inner`.
    CPString               _stepFunction @accessors(copy, property=stepFunction);
    // A string step's literals: substring's start and length, indexof's
    // needle, concat's prefix and suffix (CPNull where the property is).
    CPArray                _stepArguments @accessors(copy, property=stepArguments);
    OISTerm                _inner @accessors(property=inner);
    // What a type cast on the way asks of an object's entity: the term has a
    // value only where it holds, and is null elsewhere.
    CPPredicate            _guard @accessors(property=guard);
    // A collection's cast (Staff/NS.Manager): only its members of this type.
    CPEntityDescription    _elementType @accessors(property=elementType);
    // The key paths the term's value comes from that may hold nil: an
    // optional attribute, or any reached through a relationship.
    CPArray                _nullables @accessors(copy, property=nullables);
    // Arithmetic: numbers in it, and a number compared with it, are plain
    // numbers (Apple's SQLite store compares a computed value with an
    // NSDecimalNumber as text).
    BOOL                   _computed @accessors(property=computed);
    // A number whatever it is made of (a distance, and arithmetic on one):
    // what it meets is a number too, with no attribute to say so.
    BOOL                   _number @accessors(property=number);
    // A widening cast of an integer attribute: what the store holds is whole
    // numbers still (OISHoldsIntegers).
    BOOL                   _castOfIntegers @accessors(property=castOfIntegers);
}

- (id)init
{
    if (self = [super init])
    {
        _kind = OISTermValue;
        _computed = NO;
        _number = NO;
        _castOfIntegers = NO;
    }

    return self;
}

@end

// The values of `inner` where f(inner) is n: from lower to upper, each
// bound in or out.
@implementation OISInterval : CPObject
{
    id   _lower @accessors(property=lower);
    BOOL _lowerIn @accessors(property=lowerIn);
    id   _upper @accessors(property=upper);
    BOOL _upperIn @accessors(property=upperIn);
}

@end

var OISIntervalMake = function(/* id */ lower, /* BOOL */ lowerIn, /* id */ upper, /* BOOL */ upperIn)
{
    var interval = [[OISInterval alloc] init];

    [interval setLower:lower];
    [interval setLowerIn:lowerIn];
    [interval setUpper:upper];
    [interval setUpperIn:upperIn];

    return interval;
};

// A date of the Gregorian calendar in UTC, as dates are written.
var OISUTCDate = function(year, month, day, hour, minute, second)
{
    var date = new Date(0);

    // (Date.UTC takes a year below 100 for one of the 1900s.)
    date.setUTCFullYear(year, month, day);
    date.setUTCHours(hour, minute, second, 0);

    return date;
};

var OISStartOfYear = function(/* long long */ year)
{
    return OISUTCDate(year, 0, 1, 0, 0, 0);
};

var OISIsPlainName = function(/* CPString */ name)
{
    return name != nil && /^[A-Za-z_][A-Za-z_0-9]*$/.test(name);
};

var OISEntry = function(/* Object */ table, /* id */ key)
{
    return key != nil && Object.prototype.hasOwnProperty.call(table, key) ? table[key] : nil;
};

var OISIsNull = function(value)
{
    return value == nil || value === [CPNull null];
};

// What ODataKit asks with isKindOfClass:[NSNumber class]: a number, a
// decimal, or a boolean (which the literal's type tells apart).
var OISIsNumber = function(value)
{
    return typeof value === "number" || typeof value === "boolean" || (value != nil && [value isKindOfClass:[CPDecimalNumber class]]);
};

var OISDoubleOf = function(value)
{
    if (typeof value === "number")
        return value;

    if (typeof value === "boolean")
        return value ? 1 : 0;

    return [value doubleValue];
};

var OISDecimalOf = function(value)
{
    if ([value isKindOfClass:[CPDecimalNumber class]])
        return value;

    var x = OISDoubleOf(value);

    return isFinite(x) ? [CPDecimalNumber decimalNumberWithString:String(x)] : [CPDecimalNumber notANumber];
};

var OISRoundingDown = function()
{
    return [CPDecimalNumberHandler decimalNumberHandlerWithRoundingMode:CPRoundDown scale:0 raiseOnExactness:NO
                                                        raiseOnOverflow:NO raiseOnUnderflow:NO raiseOnDivideByZero:NO];
};

// Collection(Edm.String) is of Edm.String; nil for what is no collection.
var OISElementTypeName = function(/* CPString */ type)
{
    if (![type hasPrefix:@"Collection("] || ![type hasSuffix:@")"])
        return nil;

    return type.substring(11, type.length - 1);
};

// The function an arithmetic operator is in CPExpression: Cocoa's names.
var OISArithmeticFunction = function(/* CPString */ op)
{
    return OISEntry({ @"add": @"add:to:", @"sub": @"from:subtract:", @"mul": @"multiply:by:",
                      @"div": @"divide:by:", @"divby": @"divide:by:", @"mod": @"modulus:by:" }, op);
};

var OISComparisonOperator = function(/* CPString */ op)
{
    if (op === @"ne")
        return CPNotEqualToPredicateOperatorType;

    if (op === @"gt")
        return CPGreaterThanPredicateOperatorType;

    if (op === @"ge")
        return CPGreaterThanOrEqualToPredicateOperatorType;

    if (op === @"lt")
        return CPLessThanPredicateOperatorType;

    if (op === @"le")
        return CPLessThanOrEqualToPredicateOperatorType;

    return CPEqualToPredicateOperatorType;
};

// The operator that keeps a comparison true with its sides swapped.
var OISSwapped = function(/* CPString */ op)
{
    return OISEntry({ @"gt": @"lt", @"ge": @"le", @"lt": @"gt", @"le": @"ge" }, op) || op;
};

var OISPlainNumber = function(/* CPNumber */ number)
{
    if (![number isKindOfClass:[CPDecimalNumber class]])
        return number;

    return [number doubleValue];
};

var OISAnd = function(/* CPPredicate */ a, /* CPPredicate */ b)
{
    if (!a)
        return b;

    if (!b)
        return a;

    return [CPCompoundPredicate andPredicateWithSubpredicates:[a, b]];
};

var OISCollectSubentities = function(/* CPEntityDescription */ entity, /* CPMutableArray */ into)
{
    [into addObject:entity];

    var subentities = [entity subentities];

    for (var i = 0; i < [subentities count]; i++)
        OISCollectSubentities(subentities[i], into);
};

var OISCompare = function(/* CPExpression */ left, /* int */ type, /* CPExpression */ right, /* int */ options)
{
    return [CPComparisonPredicate predicateWithLeftExpression:left
                                              rightExpression:right
                                                     modifier:CPDirectPredicateModifier
                                                         type:type
                                                      options:options];
};

var OISConstant = function(/* id */ value)
{
    return [CPExpression expressionForConstantValue:value];
};

var OISNot = function(/* CPPredicate */ p)
{
    return [CPCompoundPredicate notPredicateWithSubpredicate:p];
};

// Whether every value of one primitive type is a value of the other, as
// it is: Int32 in Int64, Decimal or Double.
var OISWidens = function(/* CPString */ from, /* CPString */ to)
{
    if (from === to)
        return YES;

    var wider = {
            @"Edm.Byte": [@"Edm.Int16", @"Edm.Int32", @"Edm.Int64", @"Edm.Decimal", @"Edm.Single", @"Edm.Double"],
            @"Edm.SByte": [@"Edm.Int16", @"Edm.Int32", @"Edm.Int64", @"Edm.Decimal", @"Edm.Single", @"Edm.Double"],
            @"Edm.Int16": [@"Edm.Int32", @"Edm.Int64", @"Edm.Decimal", @"Edm.Single", @"Edm.Double"],
            @"Edm.Int32": [@"Edm.Int64", @"Edm.Decimal", @"Edm.Double"],
            @"Edm.Int64": [@"Edm.Decimal"],
            @"Edm.Single": [@"Edm.Double"]
        },
        types = OISEntry(wider, from);

    return types != nil && types.indexOf(to) >= 0;
};

var OISIsIntegerType = function(/* int */ type)
{
    return type == CPInteger16AttributeType || type == CPInteger32AttributeType || type == CPInteger64AttributeType;
};

var OISIsNumericType = function(/* int */ type)
{
    return OISIsIntegerType(type) || type == CPDecimalAttributeType || type == CPDoubleAttributeType || type == CPFloatAttributeType;
};

// A string known before any row is read: a literal, or tolower or toupper
// of one.
var OISConstantString = function(/* OISTerm */ t)
{
    if ([t kind] == OISTermLiteral)
        return typeof [[t literal] value] === "string" ? [[t literal] value] : nil;

    if ([t kind] == OISTermValue && ![t keyPath] && ![t variable] && ![t caseFunction] && [t expression] != nil &&
        [[t expression] expressionType] == CPConstantValueExpressionType)
    {
        var value = [[t expression] constantValue];

        return typeof value === "string" ? value : nil;
    }

    return nil;
};

// A term whose values the store holds as whole numbers: an integer
// attribute, as it is or widened by a cast.
var OISHoldsIntegers = function(/* OISTerm */ t)
{
    if ([t kind] != OISTermValue || ![t keyPath] || [t expression] || [t caseFunction] || [t stepFunction])
        return NO;

    return [t castOfIntegers] || ([t attribute] != nil && OISIsIntegerType([[t attribute] attributeType]));
};

// A number literal that is no whole number: one with a fraction, or INF,
// -INF or NaN; nil otherwise. As a decimal, for its digits (an Int64's
// worth, and more).
var OISFraction = function(/* ODataExpression */ literal)
{
    var value = [literal value];

    if (!OISIsNumber(value) || [literal literalType] === @"Edm.Boolean")
        return nil;

    var x = OISDoubleOf(value);

    if (isNaN(x) || !isFinite(x))
        return [CPDecimalNumber notANumber];

    var d = OISDecimalOf(value);

    return [[d decimalNumberByRoundingAccordingToBehavior:OISRoundingDown()] compare:d] == CPOrderedSame ? nil : d;
};

// What the string functions count is characters one at a time, a \r of a
// \r\n included, where ICU's own "." would take a \r\n whole: these are
// the patterns they are compared with, as trees (ODataRegex.j).
var OISRun = function(/* int */ minimum, /* int */ maximum)
{
    return [ODataRegex repeat:[ODataRegex any:ODataRegexAnyCodePoint] minimum:minimum maximum:maximum lazy:NO];
};

var OISAnyRun = function()
{
    return OISRun(0, CPNotFound);
};

var OISThen = function(/* CPArray */ parts)
{
    return [ODataRegex sequence:parts];
};

// x MATCHES the pattern, which MATCHES reads as it is written.
var OISMatches = function(/* CPExpression */ x, /* ODataRegex */ pattern)
{
    var text = [pattern stringInDialect:ODataRegexMatches error:nil];

    return OISCompare(x, CPMatchesPredicateOperatorType, OISConstant(text), 0);
};

// month, day, hour, minute and second: the calendar unit they count
// within (a year, a month, a day, an hour, a minute), and their own.
var OISDatePartPeriod = function(/* CPString */ f)
{
    return OISEntry({ @"month": @"year", @"day": @"month", @"hour": @"day", @"minute": @"hour", @"second": @"minute" }, f);
};

var OISDatePartUnit = function(/* CPString */ f)
{
    return OISEntry({ @"month": @"month", @"day": @"day", @"hour": @"hour", @"minute": @"minute", @"second": @"second" }, f);
};

// The start of the unit a date is in, in UTC.
var OISStartOfUnit = function(/* CPString */ unit, /* CPDate */ date)
{
    var year = date.getUTCFullYear(),
        month = unit === @"year" ? 0 : date.getUTCMonth(),
        day = unit === @"year" || unit === @"month" ? 1 : date.getUTCDate(),
        hour = unit === @"year" || unit === @"month" || unit === @"day" ? 0 : date.getUTCHours(),
        minute = unit === @"minute" ? date.getUTCMinutes() : 0;

    return OISUTCDate(year, month, day, hour, minute, 0);
};

// date plus n of a calendar unit. (A year or a month is added to the
// start of one, so no day is out of its month.)
var OISAddUnits = function(/* CPString */ unit, /* int */ n, /* CPDate */ date)
{
    var out = new Date(date.getTime());

    switch (unit)
    {
        case @"year":
            out.setUTCFullYear(out.getUTCFullYear() + n);
            break;

        case @"month":
            out.setUTCMonth(out.getUTCMonth() + n);
            break;

        case @"day":
            out.setTime(out.getTime() + n * 86400000);
            break;

        case @"hour":
            out.setTime(out.getTime() + n * 3600000);
            break;

        case @"minute":
            out.setTime(out.getTime() + n * 60000);
            break;

        default:
            out.setTime(out.getTime() + n * 1000);
            break;
    }

    return out;
};

// The most ranges a date part is asked as: an OR that long is still a
// statement SQLite takes (at most 999 variables in older versions).
var OISMaxDateRanges = 200;

#pragma mark - One translation

@implementation OISPredicateBuild : CPObject
{
    ODataPropertyMapper    _mapper @accessors(property=mapper);
    CPEntityDescription    _root @accessors(property=root);
    CPDictionary           _aliases @accessors(copy, property=aliases);
    CPMutableDictionary    _scope @accessors(property=scope);
    // Inside a count's $filter: the member counted, which a member path with
    // no variable, and $this, start from ($it is still the root).
    OISTerm                _current @accessors(property=current);
    CPDictionary           _entitiesByTypeName @accessors(copy, property=entitiesByTypeName);
    Function               _restrictedProperties @accessors(property=restrictedProperties);
    Function               _dynamicProperty @accessors(property=dynamicProperty);
    id                     _userInfo @accessors(property=userInfo);
    BOOL                   _sorting @accessors(property=sorting);
    // What was built reads inside a collection of values, or measures a
    // distance: memory's to evaluate, unless a store takes it as
    // ODataStorePredicate says it.
    BOOL                   _readsValues @accessors(property=readsValues);
    // $compute's names, and how deep one stands for another.
    CPDictionary           _computed @accessors(copy, property=computed);
    int                    _computeDepth @accessors(property=computeDepth);
    int                    _variables @accessors(property=variables);
    CPError                _error @accessors(property=error);
    // The span of a date month() and the like range over: given, by
    // attribute (+spanKeyOfAttribute:), or asked for (wanted: the attributes
    // a predicate's date parts need), or read from a context.
    CPDictionary           _spans @accessors(copy, property=spans);
    CPMutableDictionary    _wanted @accessors(property=wanted);
    CPManagedObjectContext _context @accessors(property=context);
    // OData's conditions are three-valued (URL conventions 5.1.1.1.7-9): true,
    // false, or null, which $filter leaves out as it does false. A predicate
    // says where a condition is true; for one that can be null, this says
    // where it is false, the rest being null. A condition not in it is never
    // null: false wherever it is not true.
    // PORT: an NSMapTable by the predicate's pointer in ODataKit; here an
    // object by its UID.
    Object                 _falsehoods;
}

- (id)init
{
    if (self = [super init])
    {
        _sorting = NO;
        _readsValues = NO;
        _computeDepth = 0;
        _variables = 0;
    }

    return self;
}

// p, a condition null where neither it nor f holds: f where it is false.
- (CPPredicate)condition:(CPPredicate)p falseWhere:(CPPredicate)f
{
    if (!p || !f)
        return p;

    if (!_falsehoods)
        _falsehoods = {};

    _falsehoods[[p UID]] = f;

    return p;
}

// Where p is false: what it says, for one that can be null; else
// wherever it is not true.
- (CPPredicate)falsehoodOf:(CPPredicate)p
{
    return (_falsehoods && OISEntry(_falsehoods, [p UID])) || OISNot(p);
}

- (BOOL)mayBeNull:(CPPredicate)p
{
    return _falsehoods != nil && OISEntry(_falsehoods, [p UID]) != nil;
}

// A function of terms that is null where any of them is (URL conventions
// 5.1.1.4: "If a parameter of a canonical function is null, the function
// returns null"), as has is (5.1.1.1.10), and a Boolean value itself:
// true where they are all there and c holds, false where they are and it
// does not.
- (CPPredicate)nullable:(CPPredicate)c terms:(CPArray)terms type:(int)type
{
    if (!c)
        return nil;

    var t = [self guarded:[self nullSafe:c terms:terms type:type] terms:terms whenNull:NO],
        mayBeNull = NO;

    for (var i = 0; i < [terms count]; i++)
        mayBeNull = mayBeNull || [terms[i] guard] != nil || [[terms[i] nullables] count] > 0;

    if (!mayBeNull)
        return t;

    var f = [self guarded:[self nullSafe:OISNot(c) terms:terms type:type] terms:terms whenNull:NO];

    return [self condition:t falseWhere:f];
}

- (id)fail:(int)status message:(CPString)message
{
    if (!_error)
        _error = ODataServiceError(status, message);

    return nil;
}

- (id)unsupported:(CPString)what
{
    return [self fail:501 message:what + @" is not supported here"];
}

// An alias's value, followed through aliases of aliases.
- (ODataExpression)resolve:(ODataExpression)e
{
    for (var depth = 0; e != nil && [e kind] == ODataExpressionAlias; depth++)
    {
        var value = [_aliases objectForKey:[e name]];

        if (!value || depth > 8)
            return [self fail:400 message:@"no value for the parameter alias @" + [e name]];

        e = value;
    }

    return e;
}

- (OISTerm)itTerm
{
    var t = [[OISTerm alloc] init];

    [t setKind:OISTermEntity];
    [t setEntity:_root];

    return t;
}

- (CPExpression)pathExpression:(OISTerm)t
{
    if ([t expression])
        return [t expression];

    if ([t variable])
    {
        if (![t keyPath])
            return [CPExpression expressionForVariable:[t variable]];

        // "$variable.keyPath" (generated variable names and model
        // property names only).
        return [CPExpression expressionWithFormat:@"$" + [t variable] + @"." + [t keyPath]];
    }

    return [t keyPath] ? [CPExpression expressionForKeyPath:[t keyPath]] : [CPExpression expressionForEvaluatedObject];
}

#pragma mark Types

// t (an object) is of type, or of a type derived from it: its entity is one
// of them. Apple's stores and FreeCoreData's all answer "entity" in a
// predicate, of the fetched object or one it reaches.
- (CPPredicate)object:(OISTerm)t isOfType:(CPEntityDescription)type
{
    var entity = [[OISTerm alloc] init];

    [entity setVariable:[t variable]];
    [entity setKeyPath:[t keyPath] ? [t keyPath] + @".entity" : @"entity"];

    var entities = [CPMutableArray array];

    OISCollectSubentities(type, entities);

    return OISCompare([self pathExpression:entity], CPInPredicateOperatorType, OISConstant(entities), 0);
}

// The entity type a cast or isof names: a qualified name (NS.Manager), or,
// as some clients write it, the name in quotes.
- (CPEntityDescription)typeNamed:(ODataExpression)e what:(CPString)what
{
    e = [self resolve:e];

    if (!e)
        return nil;

    var name = nil;

    if ([e kind] == ODataExpressionCast && ![e operand])
        name = [e name];

    if ([e kind] == ODataExpressionLiteral && typeof [e value] === "string")
        name = [e value];

    if (!name)
        return [self fail:400 message:what + @" takes a qualified type name, not " + [e description]];

    return [self typeForName:name what:what];
}

- (CPEntityDescription)typeForName:(CPString)name what:(CPString)what
{
    if ([name hasPrefix:@"Edm."])
        return [self unsupported:what + @" with the primitive type " + name];

    var type = [_entitiesByTypeName objectForKey:name];

    if (!type)
        return [self fail:400 message:name + @" is not an entity type of this service"];

    return type;
}

// A primitive type a cast or isof names (Edm.Decimal); nil for another.
- (CPString)primitiveTypeNamed:(ODataExpression)e
{
    e = [self resolve:e];

    if (!e)
        return nil;

    var name = nil;

    if ([e kind] == ODataExpressionCast && ![e operand])
        name = [e name];

    if ([e kind] == ODataExpressionLiteral && typeof [e value] === "string")
        name = [e value];

    return name != nil && [name hasPrefix:@"Edm."] ? name : nil;
}

// A property's value as a primitive type that holds every value of its
// own: itself, compared as the wider type. Another cast (a narrowing one,
// which the spec rounds as it sees fit, or to and from strings) is 501.
- (OISTerm)value:(OISTerm)base castTo:(CPString)type
{
    var own = [base kind] == OISTermValue && [base attribute] && ![base expression] && ![base caseFunction] && ![base stepFunction]
        ? [_mapper declaredTypeForAttribute:[base attribute]] : nil;

    if (!own || !OISWidens(own, type))
        return [self unsupported:@"A cast of " + ([base wireName] || @"a value") + (own ? @" (" + own + @")" : @"") + @" to " + type];

    if (own === type)
        return base;

    var t = [[OISTerm alloc] init];

    [t setKind:OISTermValue];
    [t setVariable:[base variable]];
    [t setKeyPath:[base keyPath]];
    [t setGuard:[base guard]];
    [t setNullables:[base nullables]];
    // Untyped by the attribute: 2.5 is a Decimal here, compared as a plain number.
    [t setComputed:YES];
    [t setCastOfIntegers:OISIsIntegerType([[base attribute] attributeType])];
    [t setWireName:@"cast(" + ([base wireName] || @"") + @"," + type + @")"];

    return t;
}

// base as type: an object that is null unless it is of the type, a
// collection of those of its members that are.
- (OISTerm)cast:(OISTerm)base to:(CPEntityDescription)type named:(CPString)name
{
    if ([base kind] != OISTermEntity && [base kind] != OISTermCollection)
        return [self unsupported:@"A cast of " + ([base wireName] || @"a value")];

    if ([base elementTypeName])
        return [self fail:400 message:[base wireName] + @" holds values, which are of no entity type"];

    if (![type isKindOfEntity:[base entity]] && ![[base entity] isKindOfEntity:type])
        return [self fail:400 message:name + @" is not derived from " + [[base entity] name] + @", nor it from " + name];

    var t = [[OISTerm alloc] init];

    [t setKind:[base kind]];
    [t setVariable:[base variable]];
    [t setKeyPath:[base keyPath]];
    [t setGuard:[base guard]];
    [t setElementType:[base elementType]];
    [t setEntity:type];
    [t setWireName:[base wireName] ? [base wireName] + @"/" + name : name];

    if (type !== [base entity] && [type isKindOfEntity:[base entity]])
    {
        if ([base kind] == OISTermCollection)
            [t setElementType:type];
        else
            [t setGuard:OISAnd([base guard], [self object:base isOfType:type])];
    }

    return t;
}

// matchesPattern(x, 'pattern') (4.01): the pattern, ECMAScript's (Part 2
// section 5.1.1.5.4), found anywhere in x, as ECMAScript's RegExp test finds
// it; MATCHES is of the whole string, so anything at all around it, one
// character at a time (ODataRegex.j).
- (CPPredicate)matchesPattern:(ODataExpression)e
{
    var args = [e arguments] || [];

    if ([args count] != 2)
        return [self fail:400 message:@"matchesPattern takes a string and a pattern"];

    var x = [self term:args[0]];

    if (!x)
        return nil;

    var pattern = [self resolve:args[1]];

    if (!pattern)
        return nil;

    if ([pattern kind] != ODataExpressionLiteral || typeof [pattern value] !== "string")
        return [self unsupported:@"matchesPattern with anything but a literal pattern"];

    if ([x kind] != OISTermValue || ([x attribute] && [[x attribute] attributeType] != CPStringAttributeType))
        return [self fail:400 message:@"matchesPattern: " + [args[0] description] + @" is not a string"];

    var error = nil,
        anywhere = [ODataRegex matchesPatternFindingECMAScript:[pattern value] error:@ref(error)];

    if (!anywhere)
    {
        if ([error code] == ODataIncrementalStoreErrorSyntax)
            return [self fail:400 message:[pattern description] + @" is not a regular expression: " + [error localizedDescription]];

        return [self unsupported:@"matchesPattern with " + [pattern description] + @": " + [error localizedDescription]];
    }

    var value = [self valueExpression:x typedBy:nil];

    if (!value)
        return nil;

    var p = OISCompare(value, CPMatchesPredicateOperatorType, OISConstant(anywhere), 0);

    return [self nullable:p terms:[x] type:CPMatchesPredicateOperatorType];
}

// isdefined(path) (Data Aggregation section 3.2.1): whether the instance
// has the property at all, null or not. Of an entity, a declared property
// or a computed one is defined, whatever its value; a name the type does
// not have is not. Known before any row is read.
- (CPPredicate)isDefined:(ODataExpression)e
{
    var path = [[e arguments] count] == 1 ? [[e arguments][0] memberPath] : nil;

    if (![path count])
        return [self fail:400 message:@"isdefined takes a property path"];

    if ([path count] == 1 && [_computed objectForKey:path[0]])
        return [CPPredicate predicateWithValue:YES];

    var entity = _root;

    for (var i = 0; i < [path count]; i++)
    {
        var property = entity ? [_mapper propertyForWireName:path[i] entity:entity] : nil;

        if (!property)
            return [CPPredicate predicateWithValue:NO];

        entity = [property isKindOfClass:[CPRelationshipDescription class]] ? [property destinationEntity] : nil;
    }

    return [CPPredicate predicateWithValue:YES];
}

// isof(Type), of $it, or isof(expression, Type).
- (CPPredicate)isOf:(ODataExpression)e
{
    var args = [e arguments] || [];

    if ([args count] != 1 && [args count] != 2)
        return [self fail:400 message:@"isof takes a type, or an expression and a type"];

    var primitive = [self primitiveTypeNamed:[args lastObject]];

    if (primitive)
    {
        // Of a type that holds its every value: true, null included (null is
        // assignable to any type). Anything else depends on the value: 501.
        if ([args count] != 2)
            return [CPPredicate predicateWithValue:NO];

        var value = [self term:args[0]];

        if (!value)
            return nil;

        return [self value:value castTo:primitive] ? [CPPredicate predicateWithValue:YES] : nil;
    }

    var type = [self typeNamed:[args lastObject] what:@"isof"];

    if (!type)
        return nil;

    var object = [args count] == 2 ? [self term:args[0]] : (_current || [self itTerm]);

    if (!object)
        return nil;

    if ([object kind] == OISTermCollection)
        return [self fail:400 message:@"isof: " + [args[0] description] + @" is a collection"];

    if ([object kind] != OISTermEntity)
        return [self unsupported:@"isof of a value"];

    var test;

    if ([[object entity] isKindOfEntity:type])
    {
        // It is, when it is there at all.
        test = [object keyPath] ? OISCompare([self pathExpression:object], CPNotEqualToPredicateOperatorType, OISConstant(nil), 0)
                                : [CPPredicate predicateWithValue:YES];
    }
    else if ([type isKindOfEntity:[object entity]])
        test = [self object:object isOfType:type];
    else
        test = [CPPredicate predicateWithValue:NO];

    return OISAnd([object guard], test);
}

// p, about terms of which some are null where their guard does not hold:
// there p is as it would be for null, whenNull.
- (CPPredicate)guarded:(CPPredicate)p terms:(CPArray)terms whenNull:(BOOL)whenNull
{
    if (!p)
        return nil;

    var guard = nil;

    for (var i = 0; i < [terms count]; i++)
        guard = OISAnd(guard, [terms[i] guard]);

    if (!guard)
        return p;

    if (whenNull)
        return [CPCompoundPredicate orPredicateWithSubpredicates:[OISNot(guard), p]];

    return OISAnd(guard, p);
}

// OData's null: a comparison with a null value is false (null ne a value
// is true), where SQL's is unknown, and NOT unknown is unknown, not true;
// and arithmetic on nil raises when a store evaluates it itself. So the
// nil test comes first.
- (CPPredicate)nullSafe:(CPPredicate)p terms:(CPArray)terms type:(int)type
{
    if (!p)
        return nil;

    var paths = [CPMutableArray array];

    for (var i = 0; i < [terms count]; i++)
        [paths addObjectsFromArray:[terms[i] nullables] || []];

    if (![paths count])
        return p;

    var tests = [CPMutableArray array],
        ne = type == CPNotEqualToPredicateOperatorType;

    for (var i = 0; i < [paths count]; i++)
        [tests addObject:OISCompare(paths[i], ne ? CPEqualToPredicateOperatorType : CPNotEqualToPredicateOperatorType, OISConstant(nil), 0)];

    [tests addObject:p];

    return ne ? [CPCompoundPredicate orPredicateWithSubpredicates:tests] : [CPCompoundPredicate andPredicateWithSubpredicates:tests];
}

// A collection member's test, where the collection is cast: of the type,
// and then the test.
- (CPPredicate)member:(OISTerm)element of:(OISTerm)collection test:(CPPredicate)test
{
    if (![collection elementType])
        return test || [CPPredicate predicateWithValue:YES];

    return OISAnd([self object:element isOfType:[collection elementType]], test);
}

#pragma mark Literals

- (id)valueOfLiteral:(ODataExpression)literal typedBy:(OISTerm)term ok:(@ref)ok
{
    var element = [term kind] == OISTermValue ? [term elementTypeName] : nil,
        value = [literal value];

    if (!element || OISIsNull(value))
        return [self valueOfLiteral:literal attribute:[term attribute] || [[term inner] attribute] ok:ok];

    // An element of a collection of values: typed as the collection says.
    @deref(ok) = YES;

    var typed = [[_mapper values] valueForJSON:value typeName:element];

    if (!OISIsNull(typed))
        return typed;

    @deref(ok) = NO;
    [self fail:400 message:[literal description] + @" is not a value of " + element];

    return nil;
}

- (id)valueOfLiteral:(ODataExpression)literal attribute:(CPAttributeDescription)attribute ok:(@ref)ok
{
    @deref(ok) = YES;

    var value = [literal value];

    if (OISIsNull(value))
        return nil;

    if (attribute)
    {
        var typed = [[_mapper values] coreDataValueForJSON:value attribute:attribute];

        if (!OISIsNull(typed))
            return typed;

        @deref(ok) = NO;
        [self fail:400 message:[literal description] + @" is not a value of " + [_mapper propertyForAttribute:attribute]];

        return nil;
    }

    var type = [literal literalType];

    if (type === @"Edm.Date" || type === @"Edm.DateTimeOffset")
        return ODataDateFromString(value);

    if (type === @"Edm.Duration")
        return ODataDurationFromString(value);

    if (type === @"Edm.Binary")
        return ODataDataFromBase64(value);

    return value;
}

// A term as an expression, a literal typed by the attribute it meets.
- (CPExpression)valueExpression:(OISTerm)t typedBy:(OISTerm)other
{
    if ([t kind] == OISTermLiteral)
    {
        var ok = YES,
            value = [self valueOfLiteral:[t literal] typedBy:other ok:@ref(ok)];

        if (ok && [other number] && value != nil && ![value isKindOfClass:[CPNumber class]])
            return [self fail:400 message:[[t literal] description] + @" is not a number"];

        if (ok && [other computed] && value != nil && [value isKindOfClass:[CPNumber class]])
            value = OISPlainNumber(value);

        return ok ? OISConstant(value) : nil;
    }

    if ([t stepFunction])
        return [self unsupported:[t stepFunction] + @"() but compared with a literal"];

    if ([t caseFunction])
    {
        var inner = [self valueExpression:[t inner] typedBy:other];

        if (!inner)
            return nil;

        return [CPExpression expressionForFunction:[t caseFunction] === @"tolower" ? @"lowercase:" : @"uppercase:" arguments:[inner]];
    }

    return [self pathExpression:t];
}

#pragma mark Terms

- (OISTerm)term:(ODataExpression)e
{
    e = [self resolve:e];

    if (!e)
        return nil;

    switch ([e kind])
    {
        case ODataExpressionLiteral:
            var t = [[OISTerm alloc] init];

            [t setKind:OISTermLiteral];
            [t setLiteral:e];

            return t;

        case ODataExpressionVariable:
            if ([e name] === @"$it")
                return [self itTerm];

            if ([e name] === @"$this")
                return _current || [self itTerm];

            var scoped = [_scope objectForKey:[e name]];

            if (scoped)
                return scoped;

            if ([[e name] hasPrefix:@"$"])
                return [self unsupported:[e name]];

            return [self fail:400 message:[e name] + @" is not a lambda variable in scope"];

        case ODataExpressionMember:
            return [self memberTerm:e];

        case ODataExpressionCount:
            return [self countTerm:e];

        case ODataExpressionUnary:
            if ([e name] === @"-")
                return [self arithmetic:@"mul" left:[e operand] right:nil negate:YES];

            return [self fail:400 message:[e description] + @" is not a value"];

        case ODataExpressionBinary:
            if (OISArithmeticFunction([e name]) || [e name] === @"mod")
                return [self arithmetic:[e name] left:[e left] right:[e right] negate:NO];

            return [self fail:400 message:[e description] + @" is not a value"];

        case ODataExpressionCall:
            return [e aggregate] ? [self aggregateTerm:e] : [self callTerm:e];

        case ODataExpressionCast:
            var base = [e operand] ? [self term:[e operand]] : (_current || [self itTerm]);

            if (!base)
                return nil;

            var type = [self typeForName:[e name] what:@"A cast"];

            return type ? [self cast:base to:type named:[e name]] : nil;

        default:
            return [self fail:400 message:[e description] + @" is not a value"];
    }
}

// PORT: -term:'s case for a count, a method of its own here.
- (OISTerm)countTerm:(ODataExpression)e
{
    var collection = [self term:[e operand]];

    if (!collection)
        return nil;

    if ([collection kind] != OISTermCollection)
        return [self fail:400 message:[[e operand] description] + @"/$count: not a collection"];

    var t = [[OISTerm alloc] init];

    [t setKind:OISTermValue];
    [t setGuard:[collection guard]];
    [t setWireName:[e description]];

    if ([collection elementType] || [e countFilter])
    {
        // The members counted: of a cast collection, those of the type;
        // with $filter, those it is true of, read from the member ($it
        // still the root, a key path from it, as in any and all).
        var element = [self elementOf:collection],
            test = nil;

        if ([e countFilter])
        {
            var outer = _current;

            _current = element;
            test = [self predicate:[e countFilter]];
            _current = outer;

            if (!test)
                return nil;
        }

        var member = [self member:element of:collection test:test],
            members = [CPExpression expressionForSubquery:[self pathExpression:collection]
                                    usingIteratorVariable:[element variable]
                                                predicate:member];

        [t setExpression:[CPExpression expressionForFunction:@"count:" arguments:[members]]];

        return t;
    }

    if ([collection elementTypeName])
    {
        // Of values: counted here.
        [t setExpression:[CPExpression expressionForFunction:@"count:" arguments:[[self pathExpression:collection]]]];

        return t;
    }

    [t setVariable:[collection variable]];
    [t setKeyPath:[collection keyPath] + @".@count"];

    return t;
}

- (OISTerm)memberTerm:(ODataExpression)e
{
    // $compute's names and a join's aliases are the root's, not a counted
    // member's.
    var named = [e operand] || _current ? nil : [_computed objectForKey:[e name]];

    if (named != nil && [named isKindOfClass:[CPEntityDescription class]])
    {
        // A join's alias: a navigation property to the joined member, which may
        // be null (an outerjoin's).
        var t = [[OISTerm alloc] init];

        [t setKind:OISTermEntity];
        [t setEntity:named];
        [t setKeyPath:[e name]];
        [t setWireName:[e name]];

        return t;
    }

    var computed = named != nil && [named isKindOfClass:[ODataExpression class]] ? named : nil;

    if (computed)
    {
        if (_computeDepth > 8)
            return [self fail:400 message:@"$compute: " + [e name] + @" stands for itself"];

        _computeDepth++;

        var t = [self term:computed];

        _computeDepth--;

        return t;
    }

    var base = [e operand] ? [self term:[e operand]] : (_current || [self itTerm]);

    if (!base)
        return nil;

    if ([base kind] == OISTermCollection)
        return [self fail:400 message:[[e operand] description] + @" is a collection: its members are reached with any or all"];

    if ([base kind] != OISTermEntity)
        return [self unsupported:@"The member " + [e name] + @" of a value"];

    var property = [_mapper propertyForWireName:[e name] entity:[base entity]];

    if (!property)
        return [self fail:400 message:[[base entity] name] + @" has no property " + [e name]];

    if (!OISIsPlainName([property name]))
        return [self unsupported:@"The property " + [e name]];

    if (_restrictedProperties && [_restrictedProperties([base entity], _sorting) containsObject:[property name]])
        return [self fail:400 message:[e name] + @" cannot be " + (_sorting ? @"sorted" : @"filtered") + @" by here"];

    var t = [[OISTerm alloc] init],
        isAttribute = [property isKindOfClass:[CPAttributeDescription class]];

    [t setGuard:[base guard]];
    [t setVariable:[base variable]];

    // A key path's property (OData.keyPath): what it stands for, reached by
    // the store in the same fetch.
    var name = isAttribute ? ([_mapper keyPathOfAttribute:property] || [property name]) : [property name];

    [t setKeyPath:[base keyPath] ? [base keyPath] + @"." + name : name];
    [t setWireName:[base wireName] ? [base wireName] + @"/" + [e name] : [e name]];

    var values = [_mapper values],
        elements = isAttribute && [values edmTypeOfAttribute:property] == ODataEdmCollection
            ? OISElementTypeName([values typeNameOfAttribute:property]) : nil;

    if (elements)
    {
        // A collection of values (Tags, a Collection(Edm.String)): an array in
        // a Transformable, which any, all and $count read here, in memory; for
        // a store that reads inside one, ODataStorePredicate says it again.
        [t setKind:OISTermCollection];
        [t setElementTypeName:elements];
        [t setExpression:[OISValuesExpression valuesOf:[self pathExpression:t] elementType:elements]];
        _readsValues = YES;
    }
    else if (isAttribute)
    {
        [t setKind:OISTermValue];
        [t setAttribute:property];

        if ([ODataGeographyPoint isKeptInCompositeAttribute:property] && [values edmTypeOfAttribute:property] == ODataEdmGeographyPoint)
        {
            // A point kept as its coordinates: it is there where they are.
            [t setNullables:[self coordinatesOf:t]];
        }
        else if ([property isOptional] || [base keyPath])
            [t setNullables:[[self pathExpression:t]]];
    }
    else
    {
        [t setKind:[property isToMany] ? OISTermCollection : OISTermEntity];
        [t setEntity:[property destinationEntity]];

        // A collection through a to-one that may be null is null where no
        // entity is related (OData 4.01 URL conventions, 5.1.1.15: "its value,
        // and the values of its components, are treated as null"), so nothing
        // about it holds there: any, all and every $count comparison leave the
        // row out. The to-one is tested first, as a store evaluating count: of
        // nothing itself raises.
        if ([property isToMany] && [base keyPath])
            [t setGuard:OISAnd([base guard], OISCompare([self pathExpression:base], CPNotEqualToPredicateOperatorType, OISConstant(nil), 0))];
    }

    return t;
}

// The latitude and the longitude of a point kept in a composite attribute:
// columns of their own, which every store compares.
- (CPArray)coordinatesOf:(OISTerm)point
{
    var coordinates = [],
        names = [@"latitude", @"longitude"];

    for (var i = 0; i < 2; i++)
    {
        var t = [[OISTerm alloc] init];

        [t setVariable:[point variable]];
        [t setKeyPath:[point keyPath] + @"." + names[i]];
        [coordinates addObject:[self pathExpression:t]];
    }

    return coordinates;
}

// Such a point compared with null: there is none where a coordinate is
// missing. (A composite compared whole is no store's to answer.)
- (CPPredicate)point:(OISTerm)point isNull:(BOOL)isNull
{
    var tests = [],
        coordinates = [self coordinatesOf:point];

    for (var i = 0; i < [coordinates count]; i++)
        [tests addObject:OISCompare(coordinates[i], isNull ? CPEqualToPredicateOperatorType : CPNotEqualToPredicateOperatorType, OISConstant(nil), 0)];

    return isNull ? [CPCompoundPredicate orPredicateWithSubpredicates:tests] : [CPCompoundPredicate andPredicateWithSubpredicates:tests];
}

- (OISTerm)arithmetic:(CPString)op left:(ODataExpression)left right:(ODataExpression)right negate:(BOOL)negate
{
    var functionName = OISArithmeticFunction(op);

    if (!functionName)
        return [self unsupported:@"The operator " + op];

    var l = [self term:left],
        r;

    if (negate)
    {
        r = [[OISTerm alloc] init];
        [r setKind:OISTermValue];
        [r setExpression:OISConstant(-1)];
    }
    else
        r = [self term:right];

    if (!l || !r)
        return nil;

    var sides = [l, r];

    for (var i = 0; i < 2; i++)
    {
        if ([sides[i] kind] == OISTermEntity || [sides[i] kind] == OISTermCollection)
            return [self fail:400 message:([sides[i] wireName] || @"an operand") + @" is not a number"];
    }

    // Operands' numbers plain, as the value compared with the result.
    var plainL = [[OISTerm alloc] init];

    [plainL setComputed:YES];
    [plainL setAttribute:[l attribute]];
    [plainL setNumber:[l number]];

    var plainR = [[OISTerm alloc] init];

    [plainR setComputed:YES];
    [plainR setAttribute:[r attribute]];
    [plainR setNumber:[r number]];

    var le = [self valueExpression:l typedBy:plainR],
        re = [self valueExpression:r typedBy:plainL];

    if (!le || !re)
        return nil;

    var t = [[OISTerm alloc] init];

    [t setKind:OISTermValue];
    [t setExpression:[CPExpression expressionForFunction:functionName arguments:[le, re]]];
    [t setAttribute:[l attribute] || [r attribute]];
    [t setGuard:OISAnd([l guard], [r guard])];
    [t setComputed:YES];
    [t setNumber:[l number] || [r number]];
    [t setNullables:[([l nullables] || []) arrayByAddingObjectsFromArray:[r nullables] || []]];

    return t;
}

// Products/aggregate(UnitPrice with sum): a key path's collection operator
// (products.@sum.unitPrice), for a path through to-one relationships to an
// attribute of the members, with sum, min, max or average, or $count.
- (OISTerm)aggregateTerm:(ODataExpression)e
{
    var a = [e aggregate];

    if ([[e operand] kind] == ODataExpressionVariable && [[e operand] name] === @"$these")
        return [self unsupported:[e description] + @" here"];

    var collection = [self term:[e operand]];

    if (!collection)
        return nil;

    if ([collection kind] != OISTermCollection)
        return [self fail:400 message:[e description] + @": not a collection"];

    var operators = { @"sum": @"@sum", @"min": @"@min", @"max": @"@max", @"average": @"@avg" };

    if ([collection elementType] || ![collection entity] || [a expression] || [a isCustom] ||
        (![a isCount] && !OISEntry(operators, [a method])) || ([a isCount] && [a path]))
        return [self unsupported:[e description]];

    var t = [[OISTerm alloc] init];

    [t setKind:OISTermValue];
    [t setGuard:[collection guard]];
    [t setVariable:[collection variable]];
    [t setWireName:[e description]];
    [t setComputed:YES];

    if ([a isCount])
    {
        [t setKeyPath:[collection keyPath] + @".@count"];

        return t;
    }

    var entity = [collection entity],
        names = [CPMutableArray array],
        attribute = nil,
        path = [a path];

    for (var i = 0; i < [path count]; i++)
    {
        var property = [_mapper propertyForWireName:path[i] entity:entity];

        if (!property)
            return [self fail:400 message:[entity name] + @" has no property " + path[i]];

        [names addObject:[property name]];

        var last = i + 1 == [path count];

        if (last && [property isKindOfClass:[CPAttributeDescription class]])
            attribute = property;
        else if (!last && [property isKindOfClass:[CPRelationshipDescription class]] && ![property isToMany])
            entity = [property destinationEntity];
        else
            return [self unsupported:[e description]];
    }

    var numeric = attribute != nil && OISIsNumericType([attribute attributeType]);

    if (!numeric && ([a method] === @"sum" || [a method] === @"average"))
        return [self fail:400 message:[e description] + @": " + [path componentsJoinedByString:@"/"] + @" is not a number"];

    if ([a method] !== @"average")
        [t setAttribute:attribute];

    [t setKeyPath:[collection keyPath] + @"." + operators[[a method]] + @"." + [names componentsJoinedByString:@"."]];

    return t;
}

// geo.distance(a, b): the great circle between two points, in metres;
// each a point attribute (an Edm.GeographyPoint) or a literal
// (geography'SRID=4326;POINT(longitude latitude)'). A number like any
// other, but measured in memory: only a store that keeps a point as its
// coordinates can measure it too, as ODataStorePredicate asks it.
- (OISTerm)distanceTerm:(ODataExpression)e
{
    var args = [e arguments] || [];

    if ([e operand] || [e namedArguments] || [args count] != 2)
        return [self fail:400 message:@"geo.distance takes two points"];

    var points = [],
        nullables = [],
        guard = nil;

    for (var i = 0; i < [args count]; i++)
    {
        var arg = args[i],
            p = [self term:arg];

        if (!p)
            return nil;

        if ([p kind] == OISTermLiteral)
        {
            var text = [[p literal] literalType] === @"Edm.GeographyPoint" ? [[p literal] value] : nil,
                point = text ? [ODataGeographyPoint pointWithWellKnownText:text] : nil;

            if (!point)
                return [self fail:400 message:[[p literal] description] + @" is not a point: geography'SRID=4326;POINT(longitude latitude)' is"];

            [points addObject:OISConstant(point)];
            continue;
        }

        if ([p kind] != OISTermValue || [p expression] || [p caseFunction] || [p stepFunction] || ![p attribute] ||
            [[_mapper values] edmTypeOfAttribute:[p attribute]] != ODataEdmGeographyPoint)
            return [self fail:400 message:[arg description] + @" is not a point: geo.distance takes two"];

        [points addObject:[self pathExpression:p]];
        [nullables addObjectsFromArray:[p nullables] || []];
        guard = OISAnd(guard, [p guard]);
    }

    var t = [[OISTerm alloc] init];

    [t setKind:OISTermValue];
    [t setExpression:[ODataGeoDistanceExpression expressionForDistanceFrom:points[0] to:points[1]]];
    [t setComputed:YES];
    [t setNumber:YES];
    _readsValues = YES;  // measured over objects read
    [t setGuard:guard];
    [t setNullables:nullables];
    [t setWireName:[e description]];

    return t;
}

- (OISTerm)callTerm:(ODataExpression)e
{
    var name = [e name];

    if (name === @"geo.distance")
        return [self distanceTerm:e];

    if ([e operand] || [e namedArguments] || name.indexOf(@".") >= 0)
        return [self unsupported:@"The function " + name];

    var args = [e arguments] || [];

    if (name === @"tolower" || name === @"toupper")
    {
        if ([args count] != 1)
            return [self fail:400 message:name + @" takes one argument"];

        var inner = [self term:args[0]];

        if (!inner)
            return nil;

        if ([inner kind] == OISTermLiteral)
        {
            var text = typeof [[inner literal] value] === "string" ? [[inner literal] value] : nil;

            if (text == nil)
                return [self fail:400 message:name + @" takes a string"];

            var t = [[OISTerm alloc] init];

            [t setKind:OISTermValue];
            [t setExpression:OISConstant(name === @"tolower" ? [text lowercaseString] : [text uppercaseString])];

            return t;
        }

        if ([inner kind] != OISTermValue)
            return [self fail:400 message:name + @" takes a string"];

        var t = [[OISTerm alloc] init];

        [t setKind:OISTermValue];
        [t setCaseFunction:name];
        [t setInner:inner];
        [t setAttribute:[inner attribute]];
        [t setGuard:[inner guard]];
        [t setNullables:[inner nullables]];

        return t;
    }

    var dateSteps = [@"year", @"date", @"month", @"day", @"hour", @"minute", @"second"],
        numberSteps = [@"floor", @"ceiling", @"round"];

    if (dateSteps.indexOf(name) >= 0 || numberSteps.indexOf(name) >= 0)
    {
        if ([args count] != 1)
            return [self fail:400 message:name + @" takes one argument"];

        var inner = [self term:args[0]];

        if (!inner)
            return nil;

        var date = dateSteps.indexOf(name) >= 0,
            type = [inner attribute] ? [[inner attribute] attributeType] : CPUndefinedAttributeType,
            fits = date ? type == CPDateAttributeType : OISIsNumericType(type);

        if ([inner kind] != OISTermValue || [inner caseFunction] || [inner stepFunction] || !fits)
            return [self fail:400 message:name + @" takes " + (date ? @"a date" : @"a number")];

        var t = [[OISTerm alloc] init];

        [t setKind:OISTermValue];
        [t setStepFunction:name];
        [t setInner:inner];
        [t setGuard:[inner guard]];
        [t setNullables:[inner nullables]];
        [t setWireName:[e description]];

        return t;
    }

    if ([@"fractionalseconds", @"time", @"totaloffsetminutes", @"totalseconds"].indexOf(name) >= 0)
        return [self unsupported:@"The function " + name + @" (year, month, day, hour, minute, second and date are)"];

    if ([@"substring", @"trim", @"indexof", @"concat"].indexOf(name) >= 0)
        return [self stringStepTerm:e];

    if (name === @"length")
    {
        if ([args count] != 1)
            return [self fail:400 message:@"length takes one argument"];

        var inner = [self term:args[0]];

        if (!inner)
            return nil;

        if ([inner kind] != OISTermValue || [inner expression] || [inner caseFunction] || ![inner keyPath] ||
            [[inner attribute] attributeType] != CPStringAttributeType)
            return [self unsupported:@"length of anything but a string property"];

        // Compared with a number, a pattern of that many characters: a key
        // path's .length is no SQL a store writes (Apple's SQLite store takes
        // every row).
        var t = [[OISTerm alloc] init];

        [t setKind:OISTermValue];
        [t setStepFunction:@"length"];
        [t setInner:inner];
        [t setGuard:[inner guard]];
        [t setNullables:[inner nullables]];

        return t;
    }

    if (name === @"cast")
    {
        if ([args count] != 1 && [args count] != 2)
            return [self fail:400 message:@"cast takes a type, or an expression and a type"];

        var primitive = [self primitiveTypeNamed:[args lastObject]];

        if (primitive)
        {
            if ([args count] != 2)
                return [self fail:400 message:@"An entity is not cast to " + primitive];

            var base = [self term:args[0]];

            return base ? [self value:base castTo:primitive] : nil;
        }

        var type = [self typeNamed:[args lastObject] what:@"cast"],
            base = !type ? nil : [args count] == 2 ? [self term:args[0]] : (_current || [self itTerm]);

        return base ? [self cast:base to:type named:[[args lastObject] description]] : nil;
    }

    if (name === @"now" && [args count] == 0)
    {
        var t = [[OISTerm alloc] init];

        [t setKind:OISTermValue];
        [t setExpression:OISConstant([CPDate date])];

        return t;
    }

    return [self unsupported:@"The function " + name];
}

#pragma mark Predicates

- (CPPredicate)predicate:(ODataExpression)e
{
    e = [self resolve:e];

    if (!e)
        return nil;

    var plain = ![e operand] && ![e namedArguments];

    switch ([e kind])
    {
        case ODataExpressionBinary:
            var name = [e name];

            if (name === @"and" || name === @"or")
            {
                var l = [self predicate:[e left]],
                    r = l ? [self predicate:[e right]] : nil;

                if (!r)
                    return nil;

                // true and null is null, false and null false; true or null is
                // true, false or null null (5.1.1.1.7, 5.1.1.1.8).
                var and = name === @"and",
                    p = and ? [CPCompoundPredicate andPredicateWithSubpredicates:[l, r]]
                            : [CPCompoundPredicate orPredicateWithSubpredicates:[l, r]];

                if (![self mayBeNull:l] && ![self mayBeNull:r])
                    return p;

                var falsehoods = [[self falsehoodOf:l], [self falsehoodOf:r]];

                return [self condition:p falseWhere:and ? [CPCompoundPredicate orPredicateWithSubpredicates:falsehoods]
                                                        : [CPCompoundPredicate andPredicateWithSubpredicates:falsehoods]];
            }

            if ([@"eq", @"ne", @"gt", @"ge", @"lt", @"le"].indexOf(name) >= 0)
                return [self compare:name left:[e left] right:[e right]];

            if (name === @"in")
                return [self in:[e left] list:[e right]];

            if (name === @"has")
                return [self has:[e left] flags:[e right]];

            return [self fail:400 message:[e description] + @" is not a condition"];

        case ODataExpressionUnary:
            if ([e name] !== @"not")
                return [self fail:400 message:[e description] + @" is not a condition"];

            var p = [self predicate:[e operand]];

            if (!p)
                return nil;

            // not null is null (5.1.1.1.9): true where p is false, false where
            // it is true.
            if (![self mayBeNull:p])
                return OISNot(p);

            return [self condition:[self falsehoodOf:p] falseWhere:p];

        case ODataExpressionLambda:
            return [self lambda:e];

        case ODataExpressionLiteral:
            if (typeof [e value] === "boolean" && [e literalType] === @"Edm.Boolean")
                return [CPPredicate predicateWithValue:[e value]];

            return [self fail:400 message:[e description] + @" is not a condition"];

        case ODataExpressionCall:
            if (plain && [e name] === @"isof")
                return [self isOf:e];

            if (plain && [e name] === @"isdefined")
                return [self isDefined:e];

            if (plain && [e name] === @"matchesPattern")
                return [self matchesPattern:e];

            if (plain)
            {
                var type = OISEntry({ @"contains": CPContainsPredicateOperatorType,
                                      @"startswith": CPBeginsWithPredicateOperatorType,
                                      @"endswith": CPEndsWithPredicateOperatorType }, [e name]);

                if (type != nil)
                {
                    if ([[e arguments] count] != 2)
                        return [self fail:400 message:[e name] + @" takes two arguments"];

                    return [self stringOperator:type name:[e name] left:[e arguments][0] right:[e arguments][1]];
                }
            }
            // fall through: a function that returns a boolean value

        default:
            var dynamicPath = [self dynamicPathOf:e];

            if (dynamicPath)
            {
                // A dynamic property on its own: is it true?
                var yes = [ODataExpression literalWithValue:YES];

                return [self dynamic:dynamicPath type:CPEqualToPredicateOperatorType literal:yes];
            }

            var t = [self term:e];

            if (!t)
                return nil;

            if ([t kind] == OISTermValue && (([t attribute] && [[t attribute] attributeType] == CPBooleanAttributeType) || [t elementTypeName] == @"Edm.Boolean"))
            {
                var p = OISCompare([self valueExpression:t typedBy:nil], CPEqualToPredicateOperatorType, OISConstant(YES), 0);

                // Null where the value is.
                return [self nullable:p terms:[t] type:CPEqualToPredicateOperatorType];
            }

            return [self fail:400 message:[e description] + @" is not a condition"];
    }
}

// tolower(Name) eq 'abc' is Name ==[c] 'abc'; tolower(Name) eq 'Abc' is
// never true. So a store that can compare without case need not lower
// every row.
- (CPPredicate)caseless:(OISTerm)wrapped type:(int)type literal:(CPString)text
{
    var folded = [wrapped caseFunction] === @"tolower" ? [text lowercaseString] : [text uppercaseString];

    if (folded !== text)
        return [CPPredicate predicateWithValue:type == CPNotEqualToPredicateOperatorType];

    var inner = [self valueExpression:[wrapped inner] typedBy:nil];

    if (!inner)
        return nil;

    return OISCompare(inner, type, OISConstant(text), CPCaseInsensitivePredicateOption);
}

#pragma mark Dynamic properties

// The names of a property the entity does not have, from $it: a name that
// is not one of its properties, and the members of it after. nil for
// anything else, or when nothing gives such properties a meaning.
- (CPArray)dynamicPathOf:(ODataExpression)e
{
    if (!_dynamicProperty || _sorting)
        return nil;

    var path = [CPMutableArray array];

    for (e = [self resolve:e]; e != nil && [e kind] == ODataExpressionMember; e = [e operand])
    {
        [path insertObject:[e name] atIndex:0];

        if (![e operand])
            break;
    }

    if (e == nil)
        return nil;

    if ([e kind] != ODataExpressionMember && !([e kind] == ODataExpressionVariable && [e name] === @"$it"))
        return nil;

    // Inside a count's $filter, a path with no variable is the member's.
    if (_current && [e kind] == ODataExpressionMember)
        return nil;

    if (![path count] || [_computed objectForKey:path[0]] || [_mapper propertyForWireName:path[0] entity:_root])
        return nil;

    return path;
}

// A dynamic property compared with a value, as the entity's handler says.
- (CPPredicate)dynamic:(CPArray)path type:(int)type literal:(ODataExpression)literal
{
    var name = [path componentsJoinedByString:@"/"];

    if ([_scope count] || _current)
        return [self unsupported:@"The dynamic property " + name + @" inside any, all or $count(...)"];

    literal = [self resolve:literal];

    if (!literal)
        return nil;

    if ([literal kind] != ODataExpressionLiteral)
        return [self unsupported:@"Comparing the dynamic property " + name + @" with anything but a value"];

    var ok = YES,
        value = [self valueOfLiteral:literal attribute:nil ok:@ref(ok)];

    if (!ok)
        return nil;

    var error = nil,
        p = _dynamicProperty(_root, path, type, value, _userInfo, @ref(error));

    if (p)
        return p;

    if (error)
    {
        if (!_error)
            _error = error;

        return nil;
    }

    return [self fail:400 message:[_root name] + @" has no property " + name];
}

// An integer property compared with a number that is no whole number. A
// SQL store (Apple's SQLite as FreeCoreData's) makes the number the
// column's type, 2.5 then being 2, and the literal typed by the attribute
// is 2 everywhere: so the comparison is put as the same one with a whole
// number, which every store answers alike (x lt 2.5: x lt 3), or as what
// it always is (x eq 2.5: never). OData compares them as decimals.
- (CPPredicate)integers:(OISTerm)l type:(int)type fraction:(ODataExpression)literal
{
    var x = OISDoubleOf([literal value]),
        below = NO,  // every value is below it (INF)
        above = NO,  // every value is above it (-INF)
        floor = nil;

    if (isNaN(x))
        return [CPPredicate predicateWithValue:type == CPNotEqualToPredicateOperatorType];
    else if (!isFinite(x))
    {
        below = x > 0;
        above = x < 0;
    }
    else
    {
        var d = OISFraction(literal),
            f = [d decimalNumberByRoundingAccordingToBehavior:OISRoundingDown()];

        // CPRoundDown is toward zero for some: -2.5's floor is -3.
        if ([f compare:d] == CPOrderedDescending)
            f = [f decimalNumberBySubtracting:[CPDecimalNumber one]];

        if ([f compare:[CPDecimalNumber decimalNumberWithString:@"9223372036854775807"]] != CPOrderedAscending)
            below = YES;
        else if ([f compare:[CPDecimalNumber decimalNumberWithString:@"-9223372036854775808"]] == CPOrderedAscending)
            above = YES;
        else
            floor = [f doubleValue];
    }

    switch (type)
    {
        case CPEqualToPredicateOperatorType:
            return [CPPredicate predicateWithValue:NO];

        case CPNotEqualToPredicateOperatorType:
            return [CPPredicate predicateWithValue:YES];

        case CPLessThanPredicateOperatorType:
        case CPLessThanOrEqualToPredicateOperatorType:
            if (below || above)
                return [CPPredicate predicateWithValue:below];

            return OISCompare([self pathExpression:l], CPLessThanOrEqualToPredicateOperatorType, OISConstant(floor), 0);

        case CPGreaterThanPredicateOperatorType:
        case CPGreaterThanOrEqualToPredicateOperatorType:
            if (below || above)
                return [CPPredicate predicateWithValue:above];

            return OISCompare([self pathExpression:l], CPGreaterThanPredicateOperatorType, OISConstant(floor), 0);

        default:
            return nil;
    }
}

- (CPPredicate)compare:(CPString)op left:(ODataExpression)left right:(ODataExpression)right
{
    var dynamicLeft = [self dynamicPathOf:left],
        dynamicRight = dynamicLeft ? nil : [self dynamicPathOf:right];

    if (dynamicLeft || dynamicRight)
    {
        if (dynamicLeft && [self dynamicPathOf:right])
            return [self unsupported:@"Comparing two dynamic properties"];

        return dynamicLeft ? [self dynamic:dynamicLeft type:OISComparisonOperator(op) literal:right]
                           : [self dynamic:dynamicRight type:OISComparisonOperator(OISSwapped(op)) literal:left];
    }

    var l = [self term:left],
        r = l ? [self term:right] : nil;

    if (!r)
        return nil;

    if ([l kind] == OISTermLiteral && [r kind] != OISTermLiteral)
    {
        var swap = l;

        l = r;
        r = swap;
        op = OISSwapped(op);
    }

    var type = OISComparisonOperator(op),
        // Where a cast leaves a side null: null eq null, null ne 'x'.
        whenNull = NO,
        againstNull = [r kind] == OISTermLiteral && OISIsNull([[r literal] value]);

    if ([r kind] == OISTermLiteral && !([l guard] && [r guard]))
    {
        if (type == CPEqualToPredicateOperatorType)
            whenNull = againstNull;

        if (type == CPNotEqualToPredicateOperatorType)
            whenNull = !againstNull;
    }

    if ([l stepFunction] && [r kind] == OISTermLiteral)
    {
        var step = [self step:l type:type literal:[r literal]];

        if (!againstNull && [@"length", @"substring", @"trim", @"indexof", @"concat"].indexOf([l stepFunction]) < 0)
        {
            // A range already says what nil is (ne includes it).
            step = type == CPNotEqualToPredicateOperatorType ? step : [self nullSafe:step terms:[l] type:type];
        }
        else if (!againstNull)
            step = [self nullSafe:step terms:[l] type:type];

        return [self guarded:step terms:[l] whenNull:whenNull];
    }

    if ([l stepFunction] || [r stepFunction])
        return [self unsupported:([l stepFunction] || [r stepFunction]) + @"() but compared with a literal"];

    if (againstNull && [l kind] == OISTermValue && ![l expression] && [l keyPath] &&
        (type == CPEqualToPredicateOperatorType || type == CPNotEqualToPredicateOperatorType) &&
        [ODataGeographyPoint isKeptInCompositeAttribute:[l attribute]])
        return [self guarded:[self point:l isNull:type == CPEqualToPredicateOperatorType] terms:[l] whenNull:whenNull];

    var comparison = [self comparison:type left:l right:r];

    if (!againstNull && [l kind] == OISTermValue)
        comparison = [self nullSafe:comparison terms:[l, r] type:type];

    return [self guarded:comparison terms:[l, r] whenNull:whenNull];
}

#pragma mark Step functions

// length(x) op n: x MATCHES a run of so many characters.
- (CPPredicate)length:(CPExpression)x type:(int)type literal:(ODataExpression)literal
{
    var value = [literal value],
        n = OISIsNumber(value) ? OISDoubleOf(value) : NaN;

    if (!OISIsNumber(value) || [literal literalType] === @"Edm.Boolean" || n != Math.floor(n) || n < 0 || n > 100000)
        return [self fail:400 message:@"length() is compared with a whole number, not " + [literal description]];

    var pattern,
        negate = NO;

    switch (type)
    {
        case CPEqualToPredicateOperatorType:
            pattern = OISRun(n, n);
            break;

        case CPNotEqualToPredicateOperatorType:
            pattern = OISRun(n, n);
            negate = YES;
            break;

        case CPGreaterThanPredicateOperatorType:
            pattern = OISRun(n + 1, CPNotFound);
            break;

        case CPGreaterThanOrEqualToPredicateOperatorType:
            pattern = OISRun(n, CPNotFound);
            break;

        case CPLessThanPredicateOperatorType:
            if (n == 0)
                return [CPPredicate predicateWithValue:NO];

            pattern = OISRun(0, n - 1);
            break;

        case CPLessThanOrEqualToPredicateOperatorType:
            pattern = OISRun(0, n);
            break;

        default:
            return [self unsupported:@"length() with that operator"];
    }

    var p = OISMatches(x, pattern);

    return negate ? OISNot(p) : p;
}

#pragma mark String steps

// substring(s, i[, n]), trim(s), indexof(s, 'x') and concat(s, 'x') or
// concat('x', s), of a string property s: compared with a literal they are
// a pattern s matches, or an equality, which a store can evaluate.
- (OISTerm)stringStepTerm:(ODataExpression)e
{
    var args = [e arguments] || [],
        name = [e name],
        wanted = name === @"trim" ? 1 : 2;

    if ([args count] != wanted && !(name === @"substring" && [args count] == 3))
        return [self fail:400 message:name + @" takes " + (name === @"substring" ? @"a string, a start and a length"
                                                                               : name === @"trim" ? @"a string" : @"two strings")];

    var terms = [CPMutableArray array];

    for (var i = 0; i < [args count]; i++)
    {
        var t = [self term:args[i]];

        if (!t)
            return nil;

        [terms addObject:t];
    }

    var property = function(/* OISTerm */ t)
        {
            return [t kind] == OISTermValue && ![t expression] && ![t caseFunction] && ![t stepFunction] && [t keyPath] &&
                   [t attribute] && [[t attribute] attributeType] == CPStringAttributeType ? t : nil;
        },
        // A literal that is a string (text: YES) or a number.
        literal = function(/* OISTerm */ t, /* BOOL */ text)
        {
            if ([t kind] != OISTermLiteral || [[t literal] literalType] === @"Edm.Boolean")
                return nil;

            var value = [[t literal] value];

            if (text)
                return typeof value === "string" ? value : nil;

            return OISIsNumber(value) && typeof value !== "boolean" ? value : nil;
        },
        inner = nil,
        stepArguments = [CPMutableArray array];

    if (name === @"concat")
    {
        var first = literal(terms[0], YES),
            second = literal(terms[1], YES);

        if (first != nil && second != nil)
        {
            // Two literals: the literal they make.
            var t = [[OISTerm alloc] init];

            [t setKind:OISTermValue];
            [t setExpression:OISConstant(first + second)];

            return t;
        }

        inner = property(first != nil ? terms[1] : terms[0]);
        [stepArguments addObject:first != nil ? first : [CPNull null]];
        [stepArguments addObject:second != nil ? second : [CPNull null]];

        if (!inner || (first == nil && second == nil))
            return [self unsupported:@"concat of anything but a string property and a literal"];
    }
    else
    {
        inner = property(terms[0]);

        if (!inner)
            return [self unsupported:name + @" of anything but a string property"];

        for (var i = 1; i < [terms count]; i++)
        {
            var value = literal(terms[i], name === @"indexof"),
                x = value != nil && typeof value !== "string" ? OISDoubleOf(value) : 0;

            if (value == nil || x < 0 || x != Math.floor(x) || x > 100000)
                return [self unsupported:name + @" with anything but " + (name === @"indexof" ? @"a literal to look for" : @"whole numbers")];

            [stepArguments addObject:typeof value === "string" ? value : x];
        }
    }

    var t = [[OISTerm alloc] init];

    [t setKind:OISTermValue];
    [t setStepFunction:name];
    [t setStepArguments:stepArguments];
    [t setInner:inner];
    [t setGuard:[inner guard]];
    [t setNullables:[inner nullables]];

    return t;
}

- (CPPredicate)stringStep:(OISTerm)t of:(CPExpression)x type:(int)type literal:(ODataExpression)literal
{
    var f = [t stepFunction],
        matches = function(/* ODataRegex */ pattern)
        {
            return OISMatches(x, pattern);
        },
        no = [CPPredicate predicateWithValue:NO];

    if (f === @"indexof")
    {
        var value = [literal value];

        if (!OISIsNumber(value) || typeof value === "boolean" || OISDoubleOf(value) != Math.floor(OISDoubleOf(value)))
            return [self fail:400 message:@"indexof() is compared with a whole number, not " + [literal description]];

        var needle = [ODataRegex literalString:[t stepArguments][0]],
            k = OISDoubleOf(value),
            // Anywhere; so many characters, none the start of the needle.
            anywhere = OISThen([OISAnyRun(), needle, OISAnyRun()]),
            clear = function(/* int */ i)
            {
                var notNeedle = OISThen([[ODataRegex look:needle behind:NO negated:YES], [ODataRegex any:ODataRegexAnyCodePoint]]);

                return [ODataRegex repeat:notNeedle minimum:i maximum:i lazy:NO];
            },
            // Found first at k; found at k or later; found before k.
            at = function(/* int */ i)
            {
                return i < 0 ? OISNot(matches(anywhere)) : matches(OISThen([clear(i), needle, OISAnyRun()]));
            },
            from = function(/* int */ i)
            {
                return matches(OISThen([clear(Math.max(i, 0)), OISAnyRun(), needle, OISAnyRun()]));
            },
            before = function(/* int */ i)
            {
                return i <= 0 ? OISNot(matches(anywhere))
                              : [CPCompoundPredicate orPredicateWithSubpredicates:[OISNot(matches(anywhere)),
                                                                                  matches(OISThen([OISRun(0, i - 1), needle, OISAnyRun()]))]];
            };

        switch (type)
        {
            case CPEqualToPredicateOperatorType:
                return at(k);

            case CPNotEqualToPredicateOperatorType:
                return OISNot(at(k));

            case CPGreaterThanOrEqualToPredicateOperatorType:
                return k < 0 ? [CPPredicate predicateWithValue:YES] : from(k);

            case CPGreaterThanPredicateOperatorType:
                return k < -1 ? [CPPredicate predicateWithValue:YES] : from(k + 1);

            case CPLessThanPredicateOperatorType:
                return before(k);

            case CPLessThanOrEqualToPredicateOperatorType:
                return before(k + 1);

            default:
                return [self unsupported:@"indexof() with that operator"];
        }
    }

    var v = typeof [literal value] === "string" ? [literal value] : nil;

    if (v == nil)
        return [self fail:400 message:f + @"() is compared with a string, not " + [literal description]];

    if (type != CPEqualToPredicateOperatorType && type != CPNotEqualToPredicateOperatorType)
        return [self unsupported:f + @"() with anything but eq and ne"];

    var match;

    if (f === @"substring")
    {
        var start = [t stepArguments][0],
            counted = [[t stepArguments] count] > 1,
            length = counted ? [t stepArguments][1] : 0;

        if (!v.length)
            match = counted && length == 0 ? [CPPredicate predicateWithValue:YES] : matches(OISRun(0, start));
        else if (counted && v.length > length)
            match = no;
        else
        {
            // Shorter than asked for: the string ends there.
            var parts = [OISRun(start, start), [ODataRegex literalString:v]];

            if (counted && v.length == length)
                parts.push(OISAnyRun());

            match = matches(OISThen(parts));
        }
    }
    else if (f === @"trim")
    {
        // PORT: Unicode's white space in ODataKit (ICU's \s under UREGEX_UWORD);
        // a RegExp's \s here, which is ECMAScript's: white space and line
        // terminators, as OData's trim has it.
        var trimmed = v.trim(),
            spaces = [ODataRegex repeat:[ODataRegex set:[[ODataRegexMember classOf:ODataRegexSpaces unicode:NO negated:NO]] negated:NO]
                                minimum:0 maximum:CPNotFound lazy:NO];

        match = trimmed !== v ? no : matches(OISThen([spaces, [ODataRegex literalString:v], spaces]));
    }
    else
    {
        // concat: what is left of the literal once the other part is taken off.
        var prefix = [t stepArguments][0] === [CPNull null] ? @"" : [t stepArguments][0],
            suffix = [t stepArguments][1] === [CPNull null] ? @"" : [t stepArguments][1];

        if (v.length < prefix.length + suffix.length || !v.startsWith(prefix) || !v.endsWith(suffix))
            match = no;
        else
        {
            var rest = v.substring(prefix.length, v.length - suffix.length);

            match = OISCompare(x, CPEqualToPredicateOperatorType, OISConstant(rest), 0);
        }
    }

    return type == CPEqualToPredicateOperatorType ? match : OISNot(match);
}

// f(x) op literal, as a range of x: year(d) eq 2025 is 2025-01-01 <= d <
// 2026-01-01 (in UTC, as dates are written), floor(p) le 18 is p < 19,
// round(p) eq 5 is 4.5 <= p < 5.5 (half away from zero). A store can use
// an index for that, and needs no function of its own.
- (CPPredicate)step:(OISTerm)t type:(int)type literal:(ODataExpression)literal
{
    var f = [t stepFunction],
        x = [self valueExpression:[t inner] typedBy:nil];

    if (!x)
        return nil;

    if (f === @"length")
        return [self length:x type:type literal:literal];

    if ([@"substring", @"trim", @"indexof", @"concat"].indexOf(f) >= 0)
        return [self stringStep:t of:x type:type literal:literal];

    var value = [literal value];

    if (OISIsNull(value))
    {
        if (type != CPEqualToPredicateOperatorType && type != CPNotEqualToPredicateOperatorType)
            return [CPPredicate predicateWithValue:NO];

        return OISCompare(x, type, OISConstant(nil), 0);
    }

    if (OISDatePartPeriod(f))
        return [self datePart:t type:type literal:literal of:x];

    // The integer n the comparison is about; a fraction makes eq false, ne
    // true, and moves lt, le, gt, ge to the integer next to it.
    var half = [CPDecimalNumber decimalNumberWithString:@"0.5"],
        one = [CPDecimalNumber one],
        attribute = [[t inner] attribute],
        interval,
        n;

    if (f === @"date")
    {
        var day = [literal literalType] === @"Edm.Date" ? ODataDateFromString(value) : nil;

        if (!day)
            return [self fail:400 message:@"date() is compared with a date, not " + [literal description]];

        n = day;
        interval = function(/* CPDate */ start)
        {
            return OISIntervalMake(start, YES, new Date(start.getTime() + 86400000), NO);
        };
    }
    else
    {
        if (!OISIsNumber(value) || [literal literalType] === @"Edm.Boolean")
            return [self fail:400 message:f + @"() is compared with a number, not " + [literal description]];

        var given = OISDecimalOf(value),
            whole = OISDecimalOf(Math.floor([given doubleValue]));

        if ([whole compare:given] != CPOrderedSame)
        {
            if (type == CPEqualToPredicateOperatorType || type == CPNotEqualToPredicateOperatorType)
                return [CPPredicate predicateWithValue:type == CPNotEqualToPredicateOperatorType];

            // f takes whole values: f < 4.5 is f <= 4, f > 4.5 is f >= 5.
            if (type == CPLessThanPredicateOperatorType)
                type = CPLessThanOrEqualToPredicateOperatorType;

            if (type == CPGreaterThanPredicateOperatorType)
                type = CPGreaterThanOrEqualToPredicateOperatorType;

            if (type == CPGreaterThanOrEqualToPredicateOperatorType)
                whole = [whole decimalNumberByAdding:one];
        }

        n = whole;

        if (f === @"year")
        {
            interval = function(/* CPDecimalNumber */ year)
            {
                return OISIntervalMake(OISStartOfYear([year doubleValue]), YES, OISStartOfYear([year doubleValue] + 1), NO);
            };
        }
        else if (f === @"floor")
        {
            interval = function(/* CPDecimalNumber */ m)
            {
                return OISIntervalMake(m, YES, [m decimalNumberByAdding:one], NO);
            };
        }
        else if (f === @"ceiling")
        {
            interval = function(/* CPDecimalNumber */ m)
            {
                return OISIntervalMake([m decimalNumberBySubtracting:one], NO, m, YES);
            };
        }
        else
        {
            interval = function(/* CPDecimalNumber */ m)
            {
                var sign = [m compare:[CPDecimalNumber zero]];

                return OISIntervalMake([m decimalNumberBySubtracting:half], sign != CPOrderedAscending && sign != CPOrderedSame,
                                       [m decimalNumberByAdding:half], sign == CPOrderedAscending);
            };
        }
    }

    var i = interval(n),
        lo = OISConstant([i lower]),
        hi = OISConstant([i upper]),
        aboveLower = OISCompare(x, [i lowerIn] ? CPGreaterThanOrEqualToPredicateOperatorType : CPGreaterThanPredicateOperatorType, lo, 0),
        belowUpper = OISCompare(x, [i upperIn] ? CPLessThanOrEqualToPredicateOperatorType : CPLessThanPredicateOperatorType, hi, 0);

    switch (type)
    {
        case CPEqualToPredicateOperatorType:
            return OISAnd(aboveLower, belowUpper);

        case CPNotEqualToPredicateOperatorType:
            // null ne n, as for any value.
            var none = OISCompare(x, CPEqualToPredicateOperatorType, OISConstant(nil), 0),
                below = OISCompare(x, [i lowerIn] ? CPLessThanPredicateOperatorType : CPLessThanOrEqualToPredicateOperatorType, lo, 0),
                above = OISCompare(x, [i upperIn] ? CPGreaterThanPredicateOperatorType : CPGreaterThanOrEqualToPredicateOperatorType, hi, 0);

            return [CPCompoundPredicate orPredicateWithSubpredicates:[none, below, above]];

        case CPLessThanPredicateOperatorType:
            return OISCompare(x, [i lowerIn] ? CPLessThanPredicateOperatorType : CPLessThanOrEqualToPredicateOperatorType, lo, 0);

        case CPLessThanOrEqualToPredicateOperatorType:
            return belowUpper;

        case CPGreaterThanPredicateOperatorType:
            return OISCompare(x, [i upperIn] ? CPGreaterThanPredicateOperatorType : CPGreaterThanOrEqualToPredicateOperatorType, hi, 0);

        case CPGreaterThanOrEqualToPredicateOperatorType:
            return aboveLower;

        default:
            return [self unsupported:f + @"() with that operator"];
    }
}

// month(d) op n, and day, hour, minute and second: not one range of d but
// one in each year (for month), month (day), day (hour), hour (minute) or
// minute (second), from the earliest d the store has to the latest, as it
// is when the request asks. month(Hired) eq 3 over 2023 to 2025 is three
// Marches, in UTC as dates are written. A store can use an index for each;
// a span of more than OISMaxDateRanges is 501.
- (CPPredicate)datePart:(OISTerm)t type:(int)type literal:(ODataExpression)literal of:(CPExpression)x
{
    var f = [t stepFunction],
        value = [literal value];

    if (!OISIsNumber(value) || [literal literalType] === @"Edm.Boolean")
        return [self fail:400 message:f + @"() is compared with a number, not " + [literal description]];

    var given = OISDoubleOf(value),
        n = Math.floor(given);

    if (n != given)
    {
        // Whole values only: f < 4.5 is f <= 4, f > 4.5 is f >= 5.
        if (type == CPEqualToPredicateOperatorType || type == CPNotEqualToPredicateOperatorType)
            return [CPPredicate predicateWithValue:type == CPNotEqualToPredicateOperatorType];

        if (type == CPLessThanPredicateOperatorType)
            type = CPLessThanOrEqualToPredicateOperatorType;

        if (type == CPGreaterThanPredicateOperatorType || type == CPGreaterThanOrEqualToPredicateOperatorType)
        {
            type = CPGreaterThanOrEqualToPredicateOperatorType;
            n += 1;
        }
    }

    var attribute = [[t inner] attribute];

    if ((!_context && !_spans && !_wanted) || !attribute || ![attribute entity])
        return [self unsupported:f + @"() of anything but a date property"];

    // The span: the earliest and the latest date there is; as given, else
    // as the context has it.
    var key = [ODataPredicateBuilder spanKeyOfAttribute:attribute];

    if (_wanted)
    {
        [_wanted setObject:attribute forKey:key];

        return [CPPredicate predicateWithValue:YES];
    }

    var bounds = [nil, nil];

    if (_spans)
    {
        var span = [_spans objectForKey:key];

        if ([span count] != 2)
            return [self fail:500 message:f + @"(): the span of " + key + @" was not read"];

        for (var i = 0; i < 2; i++)
            bounds[i] = [span[i] isKindOfClass:[CPDate class]] ? span[i] : nil;
    }

    // PORT: the context is read as ODataKit reads it, with a fetch that
    // answers at once: of a store that does (the in-memory one), not of an
    // ODataIncrementalStore, whose fetches are answered later.
    for (var i = 0; i < 2 && !_spans; i++)
    {
        var fetch = [[CPFetchRequest alloc] init];

        [fetch setEntity:[attribute entity]];
        [fetch setPredicate:OISCompare([CPExpression expressionForKeyPath:[attribute name]], CPNotEqualToPredicateOperatorType, OISConstant(nil), 0)];
        [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:[attribute name] ascending:i == 0]]];
        [fetch setFetchLimit:1];

        var error = nil,
            rows = [_context executeFetchRequest:fetch error:@ref(error)];

        if (!rows)
            return [self fail:500 message:f + @"() could not read the dates: " + [error localizedDescription]];

        var date = [[rows firstObject] valueForKey:[attribute name]];

        bounds[i] = date != nil && [date isKindOfClass:[CPDate class]] ? date : nil;
    }

    var different = type == CPNotEqualToPredicateOperatorType;

    if (!bounds[0] || !bounds[1])
        return [CPPredicate predicateWithValue:different];

    var period = OISDatePartPeriod(f),
        part = OISDatePartUnit(f),
        // Month and day count from 1; hour, minute and second from 0.
        base = part === @"month" || part === @"day" ? 1 : 0,
        shortest = period === @"year" ? 365 * 86400.0 : period === @"month" ? 28 * 86400.0
                 : period === @"day" ? 86400.0 : period === @"hour" ? 3600.0 : 60.0;

    if ((bounds[1].getTime() - bounds[0].getTime()) / 1000 / shortest + 1 > OISMaxDateRanges)
        return [self unsupported:f + @"() over " + [attribute name] + @", whose dates span more than " + OISMaxDateRanges + @" of what it counts in,"];

    var op = different ? CPEqualToPredicateOperatorType : type,
        ranges = [],
        start = OISStartOfUnit(period, bounds[0]);

    while (start.getTime() <= bounds[1].getTime())
    {
        var end = OISAddUnits(period, 1, start),
            // The start of the k-th unit of this period, held inside it (day 31
            // of April is its end).
            at = function(/* int */ k)
            {
                if (k <= base)
                    return start;

                var d = OISAddUnits(part, k - base, start);

                return d.getTime() > end.getTime() ? end : d;
            },
            lo,
            hi;

        switch (op)
        {
            case CPEqualToPredicateOperatorType:
                lo = at(n);
                hi = at(n + 1);
                break;

            case CPLessThanPredicateOperatorType:
                lo = start;
                hi = at(n);
                break;

            case CPLessThanOrEqualToPredicateOperatorType:
                lo = start;
                hi = at(n + 1);
                break;

            case CPGreaterThanPredicateOperatorType:
                lo = at(n + 1);
                hi = end;
                break;

            case CPGreaterThanOrEqualToPredicateOperatorType:
                lo = at(n);
                hi = end;
                break;

            default:
                return [self unsupported:f + @"() with that operator"];
        }

        // A unit that is not there (day 31 of April) is where it would end.
        if (n < base || (op == CPEqualToPredicateOperatorType && at(n).getTime() == end.getTime()))
        {
            if (op == CPEqualToPredicateOperatorType)
                lo = hi = end;
        }

        if (lo.getTime() < hi.getTime())
        {
            if (ranges.length && ranges[ranges.length - 1][1].getTime() == lo.getTime())
                ranges[ranges.length - 1] = [ranges[ranges.length - 1][0], hi];
            else
                ranges.push([lo, hi]);
        }

        start = end;
    }

    var each = [CPMutableArray array];

    for (var i = 0; i < ranges.length; i++)
        [each addObject:OISAnd(OISCompare(x, CPGreaterThanOrEqualToPredicateOperatorType, OISConstant(ranges[i][0]), 0),
                               OISCompare(x, CPLessThanPredicateOperatorType, OISConstant(ranges[i][1]), 0))];

    var any = [each count] == 1 ? each[0]
            : [each count] ? [CPCompoundPredicate orPredicateWithSubpredicates:each] : [CPPredicate predicateWithValue:NO];

    if (!different)
        return any;

    // null ne n, as for any value.
    var none = OISCompare(x, CPEqualToPredicateOperatorType, OISConstant(nil), 0);

    return [CPCompoundPredicate orPredicateWithSubpredicates:[none, OISNot(any)]];
}

- (CPPredicate)comparison:(int)type left:(OISTerm)l right:(OISTerm)r
{
    if ([l caseFunction] && OISConstantString(r) != nil &&
        (type == CPEqualToPredicateOperatorType || type == CPNotEqualToPredicateOperatorType))
        return [self caseless:l type:type literal:OISConstantString(r)];

    // A to-one relationship compares only with null.
    if ([l kind] == OISTermEntity || [r kind] == OISTermEntity)
    {
        var entity = [l kind] == OISTermEntity ? l : r,
            other = entity === l ? r : l,
            isNull = [other kind] == OISTermLiteral && OISIsNull([[other literal] value]);

        if (!isNull || (type != CPEqualToPredicateOperatorType && type != CPNotEqualToPredicateOperatorType))
            return [self unsupported:@"Comparing " + ([entity wireName] || @"an entity") + @" with anything but null"];

        // $it, or a lambda's variable, is there (a cast of it may not be).
        if (![entity keyPath])
            return [CPPredicate predicateWithValue:type == CPNotEqualToPredicateOperatorType];

        return OISCompare([self pathExpression:entity], type, OISConstant(nil), 0);
    }

    var sides = [l, r];

    for (var i = 0; i < 2; i++)
    {
        if ([sides[i] kind] == OISTermCollection)
            return [self fail:400 message:[sides[i] wireName] + @" is a collection: use any, all or $count"];
    }

    if ([r kind] == OISTermLiteral && OISHoldsIntegers(l) && OISFraction([r literal]))
    {
        var whole = [self integers:l type:type fraction:[r literal]];

        if (whole)
            return whole;
    }

    var le = [self valueExpression:l typedBy:r],
        re = le ? [self valueExpression:r typedBy:l] : nil;

    if (!re)
        return nil;

    return OISCompare(le, type, re, 0);
}

- (CPPredicate)stringOperator:(int)type name:(CPString)name left:(ODataExpression)left right:(ODataExpression)right
{
    var l = [self term:left],
        r = l ? [self term:right] : nil;

    if (!r)
        return nil;

    return [self nullable:[self stringOperator:type name:name leftTerm:l rightTerm:r] terms:[l, r] type:type];
}

- (CPPredicate)stringOperator:(int)type name:(CPString)name leftTerm:(OISTerm)l rightTerm:(OISTerm)r
{
    if ([l kind] != OISTermValue && [l kind] != OISTermLiteral)
        return [self fail:400 message:name + @" takes strings"];

    if ([l caseFunction] && OISConstantString(r) != nil)
    {
        var text = OISConstantString(r),
            folded = [l caseFunction] === @"tolower" ? [text lowercaseString] : [text uppercaseString];

        if (folded !== text)
            return [CPPredicate predicateWithValue:NO];

        var inner = [self valueExpression:[l inner] typedBy:nil];

        return inner ? OISCompare(inner, type, OISConstant(text), CPCaseInsensitivePredicateOption) : nil;
    }

    var le = [self valueExpression:l typedBy:r],
        re = le ? [self valueExpression:r typedBy:l] : nil;

    return re ? OISCompare(le, type, re, 0) : nil;
}

// Flags has NS.Colour'Red,Blue': the value has every bit the member has.
// A predicate has no bitwise and a store evaluates, but an enumeration's
// values are few: the flags one's are the combinations of its members'
// bits, a plain one's its members'. So it is Flags IN those that have
// the bits.
- (CPPredicate)has:(ODataExpression)left flags:(ODataExpression)right
{
    var l = [self term:left];

    if (!l)
        return nil;

    var literal = [self resolve:right];

    if (!literal)
        return nil;

    var attribute = [l attribute],
        schema = [_mapper schema],
        type = attribute ? [schema enumTypeNamed:[[_mapper values] typeNameOfAttribute:attribute] || @""] : nil;

    if ([l kind] != OISTermValue || [l caseFunction] || [l stepFunction] || [l expression] || !type)
        return [self fail:400 message:@"has: " + [left description] + @" is not an enumeration"];

    var core = [attribute attributeType],
        // Kept as text, each value is its canonical text (ODataEnumText).
        text = core == CPStringAttributeType;

    if (!text && !OISIsIntegerType(core))
        return [self fail:400 message:@"has: " + [left description] + @" is kept as neither a number nor text"];

    if ([literal kind] != ODataExpressionLiteral || [schema qualifiedName:[literal literalType] || @""] !== [type qualifiedName])
        return [self fail:400 message:@"has takes a value of " + [type qualifiedName] + @", not " + [literal description]];

    var mask = text ? ODataEnumValue(type, [[literal value] description]) : [[_mapper values] coreDataValueForJSON:[literal value] attribute:attribute];

    if (!OISIsNumber(mask) || typeof mask === "boolean")
        return [self fail:400 message:[literal description] + @" is not a value of " + [type qualifiedName]];

    // PORT: a long long's bits in ODataKit; a BigInt's here, a number's
    // bitwise operators being of 32 bits.
    var bits = BigInt(OISDoubleOf(mask)),
        values = [CPMutableArray array],
        members = [type memberNames],
        zero = BigInt(0),
        one = BigInt(1);

    if ([type isFlags])
    {
        var all = zero,
            count = 0;

        for (var i = 0; i < [members count]; i++)
            all |= BigInt(OISDoubleOf([[type values] objectForKey:members[i]]));

        for (var rest = all; rest > zero; rest >>= one)
            count += (rest & one) == one ? 1 : 0;

        if (all < zero || count > 16)
            return [self unsupported:@"has on " + [type qualifiedName] + @", with more than 16 flags"];

        // Every subset of the members' bits, from all of them down to none.
        for (var subset = all; ; subset = (subset - one) & all)
        {
            if ((subset & bits) == bits)
                [values addObject:Number(subset)];

            if (subset == zero)
                break;
        }
    }
    else
    {
        for (var i = 0; i < [members count]; i++)
        {
            var value = BigInt(OISDoubleOf([[type values] objectForKey:members[i]]));

            if ((value & bits) == bits)
                [values addObject:Number(value)];
        }
    }

    if (text)
    {
        var texts = [CPMutableArray array];

        for (var i = 0; i < [values count]; i++)
            [texts addObject:ODataEnumText(type, values[i])];

        values = texts;
    }

    var p = [values count] ? OISCompare([self pathExpression:l], CPInPredicateOperatorType, OISConstant(values), 0)
                           : [CPPredicate predicateWithValue:NO];

    return [self nullable:p terms:[l] type:CPInPredicateOperatorType];
}

- (CPPredicate)in:(ODataExpression)left list:(ODataExpression)list
{
    var dynamicPath = [self dynamicPathOf:left];

    if (dynamicPath)
    {
        // Each, as eq.
        list = [self resolve:list];

        if (!list)
            return nil;

        if ([list kind] != ODataExpressionList)
            return [self unsupported:@"in with anything but a list of values"];

        var each = [CPMutableArray array],
            items = [list arguments];

        for (var i = 0; i < [items count]; i++)
        {
            var p = [self dynamic:dynamicPath type:CPEqualToPredicateOperatorType literal:items[i]];

            if (!p)
                return nil;

            [each addObject:p];
        }

        return [CPCompoundPredicate orPredicateWithSubpredicates:each];
    }

    var l = [self term:left];

    if (!l)
        return nil;

    list = [self resolve:list];

    if (!list)
        return nil;

    if ([list kind] != ODataExpressionList)
        return [self unsupported:@"in with anything but a list of values"];

    if ([l kind] != OISTermValue)
        return [self fail:400 message:[left description] + @" is not a value"];

    var items = [list arguments];

    if ([l stepFunction])
    {
        // year(d) in (2024,2025): each, as eq.
        var each = [CPMutableArray array];

        for (var i = 0; i < [items count]; i++)
        {
            var value = [self resolve:items[i]];

            if (!value)
                return nil;

            if ([value kind] != ODataExpressionLiteral)
                return [self unsupported:@"in with anything but a list of values"];

            var p = [self step:l type:CPEqualToPredicateOperatorType literal:value];

            if (!p)
                return nil;

            [each addObject:p];
        }

        var any = [CPCompoundPredicate orPredicateWithSubpredicates:each];

        return [self guarded:[self nullSafe:any terms:[l] type:CPInPredicateOperatorType] terms:[l] whenNull:NO];
    }

    var values = [CPMutableArray array],
        integers = OISHoldsIntegers(l),
        hasNull = NO;

    for (var i = 0; i < [items count]; i++)
    {
        var value = [self resolve:items[i]];

        if (!value)
            return nil;

        if ([value kind] != ODataExpressionLiteral)
            return [self unsupported:@"in with anything but a list of values"];

        // An integer property is no number with a fraction (comparison:).
        if (integers && OISFraction(value))
            continue;

        var ok = YES,
            typed = [self valueOfLiteral:value typedBy:l ok:@ref(ok)];

        if (!ok)
            return nil;

        hasNull = hasNull || typed == nil;
        [values addObject:typed != nil ? typed : [CPNull null]];
    }

    if (![values count])
        return [CPPredicate predicateWithValue:NO];

    var p = OISCompare([self valueExpression:l typedBy:nil], CPInPredicateOperatorType, OISConstant(values), 0);

    if (!hasNull)
        p = [self nullSafe:p terms:[l] type:CPInPredicateOperatorType];

    return [self guarded:p terms:[l] whenNull:hasNull];
}

// count:(SUBQUERY(collection, $variable, the member's test)).
// PORT: a block inside -lambda: in ODataKit.
- (CPExpression)count:(OISTerm)collection variable:(CPString)variable element:(OISTerm)element where:(CPPredicate)test
{
    var subquery = [CPExpression expressionForSubquery:[self pathExpression:collection]
                                 usingIteratorVariable:variable
                                             predicate:[self member:element of:collection test:test]];

    return [CPExpression expressionForFunction:@"count:" arguments:[subquery]];
}

- (CPPredicate)lambda:(ODataExpression)e
{
    var collection = [self term:[e operand]];

    if (!collection)
        return nil;

    if ([collection kind] != OISTermCollection)
        return [self fail:400 message:[[e operand] description] + @"/" + [e name] + @": " + [[e operand] description] + @" is not a collection"];

    var all = [e name] === @"all",
        zero = OISConstant(0);

    if (![e body] && all)
        return [self fail:400 message:@"all needs a condition"];

    if (![e body] && ![collection elementType])
    {
        var count = [CPExpression expressionForFunction:@"count:" arguments:[[self pathExpression:collection]]];

        return [self any:collection count:count falseCount:count];
    }

    var element = [self elementOf:collection];

    if (![e body])
    {
        var count = [self count:collection variable:[element variable] element:element where:nil];

        return [self any:collection count:count falseCount:count];
    }

    [element setWireName:[e variable]];

    var variable = [element variable],
        outer = [_scope objectForKey:[e variable]];

    [_scope setObject:element forKey:[e variable]];

    var body = [self predicate:[e body]];

    if (outer)
        [_scope setObject:outer forKey:[e variable]];
    else
        [_scope removeObjectForKey:[e variable]];

    if (!body)
        return nil;

    // any: some element matches; all: none fails to. Of a cast collection,
    // its elements of the type.
    var notTrue = OISNot(body);

    if (!all)
    {
        if (![collection guard] && ![self mayBeNull:body])
        {
            var count = [self count:collection variable:variable element:element where:body];

            return [self any:collection count:count falseCount:count];
        }

        // False where no member's condition is true or null: none could be.
        var notFalse = [self mayBeNull:body] ? OISNot([self falsehoodOf:body]) : body;

        return [self any:collection count:[self count:collection variable:variable element:element where:body]
                                falseCount:[self count:collection variable:variable element:element where:notFalse]];
    }

    var p = [self guarded:OISCompare([self count:collection variable:variable element:element where:notTrue], CPEqualToPredicateOperatorType, zero, 0)
                    terms:[collection]
                 whenNull:NO];

    if (![collection guard] && ![self mayBeNull:body])
        return p;

    // False where some member's condition is false; null where the
    // collection is, or none is false and some null.
    var f = [self guarded:OISCompare([self count:collection variable:variable element:element where:[self falsehoodOf:body]],
                                     CPGreaterThanPredicateOperatorType, zero, 0)
                    terms:[collection]
                 whenNull:NO];

    return [self condition:p falseWhere:f];
}

// any: true where count is more than 0. Of a collection that may be null
// (through a null to-one, or a cast that does not hold: its guard), null
// there (URL conventions 5.1.1.15); else false where falseCount, the
// members that are not known not to match, is 0.
- (CPPredicate)any:(OISTerm)collection count:(CPExpression)count falseCount:(CPExpression)falseCount
{
    var zero = OISConstant(0),
        p = [self guarded:OISCompare(count, CPGreaterThanPredicateOperatorType, zero, 0) terms:[collection] whenNull:NO];

    if (![collection guard] && count === falseCount)
        return p;

    var f = [self guarded:OISCompare(falseCount, CPEqualToPredicateOperatorType, zero, 0) terms:[collection] whenNull:NO];

    return [self condition:p falseWhere:f];
}

// A new variable for the members of a collection.
- (OISTerm)elementOf:(OISTerm)collection
{
    var element = [[OISTerm alloc] init];

    [element setKind:OISTermEntity];
    [element setVariable:@"v" + _variables++];
    [element setEntity:[collection entity]];

    if ([collection elementTypeName])
    {
        // A value, which may be null.
        [element setKind:OISTermValue];
        [element setElementTypeName:[collection elementTypeName]];
        [element setNullables:[[self pathExpression:element]]];
    }

    return element;
}

@end

// TRUEPREDICATE or FALSEPREDICATE: 1 or 0; anything else -1.
var OISConstantOf = function(/* CPPredicate */ p)
{
    if ([p isKindOfClass:[CPCompoundPredicate class]] || [p isKindOfClass:[CPComparisonPredicate class]])
        return -1;

    var format = [p predicateFormat];

    return format === @"TRUEPREDICATE" ? 1 : format === @"FALSEPREDICATE" ? 0 : -1;
};

// A lambda's count:(SUBQUERY(...)), its predicate simplified: of none,
// 0; of every member, the collection's count (as any() is).
var OISSimplifiedExpression = function(/* CPExpression */ e)
{
    if ([e expressionType] == CPSubqueryExpressionType)
    {
        var inner = OISSimplified([e predicate]);

        return inner === [e predicate] ? e : [CPExpression expressionForSubquery:[e collection] usingIteratorVariable:[e variable] predicate:inner];
    }

    if ([e expressionType] == CPFunctionExpressionType && [e function] === @"count:" && [[e arguments] count] == 1)
    {
        var argument = OISSimplifiedExpression([e arguments][0]);

        if ([argument expressionType] == CPSubqueryExpressionType && [[argument collection] isKindOfClass:[CPExpression class]])
        {
            var constant = OISConstantOf([argument predicate]);

            if (constant == 0)
                return OISConstant(0);

            if (constant == 1)
                return [CPExpression expressionForFunction:@"count:" arguments:[[argument collection]]];
        }

        return argument === [e arguments][0] ? e : [CPExpression expressionForFunction:@"count:" arguments:[argument]];
    }

    return e;
};

// The predicate without the constants a term can come to (isof of a type
// the value has, a guard that always holds): x AND TRUEPREDICATE is x,
// inside a lambda's subquery too, where Apple's SQLite store cannot have
// one (an unsupported count:(SUBQUERY(...)), 501). An AND within an AND
// (or an OR within an OR) is made one: that store narrows a subquery's
// variable to a type only by an entity IN {...} directly under the
// subquery's AND, and without it cannot find a property of a subentity
// (the same 501).
var OISSimplified = function(/* CPPredicate */ p)
{
    if (p == nil)
        return nil;

    if ([p isKindOfClass:[CPCompoundPredicate class]])
    {
        var type = [p compoundPredicateType],
            kept = [CPMutableArray array],
            changed = NO,
            subpredicates = [p subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
        {
            var sub = subpredicates[i],
                simple = OISSimplified(sub),
                constant = OISConstantOf(simple);

            changed = changed || simple !== sub;

            if (type == CPNotPredicateType)
            {
                if (constant >= 0)
                    return [CPPredicate predicateWithValue:!constant];
            }
            else if (constant == (type == CPAndPredicateType ? 0 : 1))
                return [CPPredicate predicateWithValue:!!constant];  // decides it
            else if (constant >= 0)
            {
                changed = YES;  // changes nothing
                continue;
            }

            if (type != CPNotPredicateType && [simple isKindOfClass:[CPCompoundPredicate class]] && [simple compoundPredicateType] == type)
            {
                [kept addObjectsFromArray:[simple subpredicates]];
                changed = YES;  // (a AND b) AND c is a AND b AND c
                continue;
            }

            [kept addObject:simple];
        }

        if (!changed)
            return p;

        if (type == CPNotPredicateType)
            return OISNot([kept firstObject]);

        if (![kept count])
            return [CPPredicate predicateWithValue:type == CPAndPredicateType];

        if ([kept count] == 1)
            return [kept firstObject];

        return [[CPCompoundPredicate alloc] initWithType:type subpredicates:kept];
    }

    if ([p isKindOfClass:[CPComparisonPredicate class]])
    {
        if ([p predicateOperatorType] == CPCustomSelectorPredicateOperatorType)
            return p;

        var left = OISSimplifiedExpression([p leftExpression]),
            right = OISSimplifiedExpression([p rightExpression]);

        if (left === [p leftExpression] && right === [p rightExpression])
            return p;

        var simple = [CPComparisonPredicate predicateWithLeftExpression:left rightExpression:right
                                                               modifier:[p comparisonPredicateModifier]
                                                                   type:[p predicateOperatorType] options:[p options]];

        // Two constants (a count of none against 0): what it comes to.
        if ([left expressionType] == CPConstantValueExpressionType && [right expressionType] == CPConstantValueExpressionType)
            return [CPPredicate predicateWithValue:!![simple evaluateWithObject:nil]];

        return simple;
    }

    return p;
};

// PORT: ODataKit's NSSortDescriptor with a comparator, which CPSortDescriptor
// has none of: each object's value of an expression, compared, nulls first,
// as OData sorts them ascending.
@implementation OISValueSortDescriptor : CPSortDescriptor
{
    CPExpression _value;
}

- (id)initWithValue:(CPExpression)value ascending:(BOOL)ascending
{
    if (self = [super initWithKey:@"self" ascending:ascending])
        _value = value;

    return self;
}

- (id)valueOf:(id)object
{
    var x = nil;

    try
    {
        x = [_value expressionValueWithObject:object context:nil];
    }
    catch (exception)
    {
        x = nil;
    }

    return x === [CPNull null] ? nil : x;
}

- (CPComparisonResult)compareObject:(id)a withObject:(id)b
{
    var x = [self valueOf:a],
        y = [self valueOf:b],
        result;

    if (x == nil || y == nil)
        result = x == nil && y == nil ? CPOrderedSame : (x == nil ? CPOrderedAscending : CPOrderedDescending);
    else
        result = [x compare:y];

    return [self ascending] ? result : -result;
}

- (id)reversedSortDescriptor
{
    return [[OISValueSortDescriptor alloc] initWithValue:_value ascending:![self ascending]];
}

@end

#pragma mark - The builder

// A property an entity does not have (a dynamic property of an open type),
// compared with a value: its path of names from the entity (Priority, or
// Variables/amount), the operator (equal, not equal, greater, greater or
// equal, less, less or equal) as the comparison reads with the property
// on the left, and the value (a number, string, boolean, CPDate, ...; nil
// for null). The predicate over the entity it stands for; nil with an
// error to refuse the comparison, nil without one for a property that is
// not there (400). userInfo is the builder's (a service's: the request).
//
//   function(entity, path, type, value, userInfo, /* @ref */ error) -> CPPredicate

@implementation ODataPredicateBuilder : CPObject
{
    ODataPropertyMapper _mapper @accessors(readonly, getter=mapper);
    // The entity each qualified type name stands for, for casts and isof.
    CPDictionary        _entitiesByTypeName @accessors(copy, property=entitiesByTypeName);
    // Properties (Core Data names) of an entity that $filter (sorting: NO) or
    // $orderby (YES) may not use; a use is a 400.
    //   function(entity, sorting) -> CPSet
    Function            _restrictedProperties @accessors(property=restrictedProperties);
    // What $filter's comparisons of a name the entity does not have -- on
    // its own, or members after it -- with a value stand for: eq ne gt ge lt
    // le, in (each value as eq), and the name alone as a condition (eq true).
    // Only of $it, not inside any or all (501), and a dynamic property is
    // compared with a value, not another property; anything else it is used
    // in is a 400, as an unknown name's. nil, the default: every such name is
    // unknown.
    Function            _dynamicProperty @accessors(property=dynamicProperty);
    // What the functions are handed: whatever one use of the builder is for
    // (a service's, the request it answers). nil, the default.
    id                  _userInfo @accessors(readonly, getter=userInfo);
}

- (id)initWithMapper:(ODataPropertyMapper)mapper
{
    if (self = [super init])
        _mapper = mapper;

    return self;
}

// A builder like this one, the same in all but its userInfo: cheap, for
// the length of one request.
- (id)builderWithUserInfo:(id)userInfo
{
    var builder = [[[self class] alloc] initWithMapper:_mapper];

    [builder setEntitiesByTypeName:_entitiesByTypeName];
    [builder setRestrictedProperties:_restrictedProperties];
    [builder setDynamicProperty:_dynamicProperty];
    [builder _setUserInfo:userInfo];

    return builder;
}

- (void)_setUserInfo:(id)userInfo
{
    _userInfo = userInfo;
}

- (OISPredicateBuild)buildForEntity:(CPEntityDescription)entity aliases:(CPDictionary)aliases
{
    var build = [[OISPredicateBuild alloc] init];

    [build setMapper:_mapper];
    [build setRoot:entity];
    [build setAliases:aliases || @{}];
    [build setScope:[CPMutableDictionary dictionary]];
    [build setEntitiesByTypeName:_entitiesByTypeName || @{}];
    [build setRestrictedProperties:_restrictedProperties];
    [build setDynamicProperty:_dynamicProperty];
    [build setUserInfo:_userInfo];

    return build;
}

// A boolean expression over the entity's properties: eq ne gt ge lt le in,
// and or not, add sub mul div mod, contains startswith endswith, tolower
// toupper length now, any and all over to-many relationships, $count of a
// to-many relationship, parameter aliases; any and all over an attribute's
// collection of values (Tags/any(t:t eq 'x'), of a Transformable attribute
// holding an array, its OData.type a Collection(...)) and its $count, the
// literals typed by the collection's element type: a predicate for memory
// (-expressionIsForMemory:...), which ODataStorePredicate puts in the form
// a store that reads inside such an array takes; geo.distance between
// point attributes (Edm.GeographyPoint) and point literals, in metres, as
// an ODataGeoDistanceExpression: a value for memory, which
// ODataStorePredicate likewise puts in a store's form; type casts
// (NS.Manager/Budget,
// Boss/NS.Manager, Staff/NS.Manager/$count, cast(Boss,NS.Manager)) and
// isof(NS.Manager), isof(Boss,NS.Manager); year, date, floor, ceiling and
// round compared with a literal, as a range of their argument (year(d) eq
// 2025 is 2025-01-01 <= d < 2026-01-01); with a context, month, day, hour,
// minute and second as well, as a range in each year (month(d) eq 3),
// month, day, hour or minute the dates the context reads span; has, of an
// enumeration kept as a number, as IN the values with the bits.
//
// A cast asks an object's type with "entity IN {the type, its
// subentities}", which Apple's stores and FreeCoreData's answer, of the
// fetched object and of one it reaches. What reads a cast object is behind
// that test, in an AND, so a store that evaluates the predicate itself
// never asks an Employee for a Manager's property; where the object is not
// of the type, the cast is null (Default.Manager/Budget eq null holds for
// every Employee that is not a Manager).
- (CPPredicate)predicateForExpression:(ODataExpression)expression
                               entity:(CPEntityDescription)entity
                              aliases:(CPDictionary)aliases
                                error:(@ref)error
{
    return [self predicateForExpression:expression entity:entity aliases:aliases context:nil error:error];
}

// The context to read the span of a date from, for month() and the rest.
- (CPPredicate)predicateForExpression:(ODataExpression)expression
                               entity:(CPEntityDescription)entity
                              aliases:(CPDictionary)aliases
                              context:(CPManagedObjectContext)context
                                error:(@ref)error
{
    var build = [self buildForEntity:entity aliases:aliases];

    [build setContext:context];

    var predicate = OISSimplified([build predicate:expression]);

    if (!predicate && error)
        @deref(error) = [build error] || ODataServiceError(400, @"The filter does not apply");

    return predicate;
}

+ (CPString)spanKeyOfAttribute:(CPAttributeDescription)attribute
{
    return [[attribute entity] name] + @"." + [attribute name];
}

// The same, month() and the rest ranging over the spans given (by
// +spanKeyOfAttribute:, each [earliest, latest], CPNull where there is
// none), not over a context: what a service reads through its handlers.
// One not given is 500.
- (CPPredicate)predicateForExpression:(ODataExpression)expression
                               entity:(CPEntityDescription)entity
                              aliases:(CPDictionary)aliases
                             computed:(CPDictionary)computed
                                spans:(CPDictionary)spans
                                error:(@ref)error
{
    var build = [self buildForEntity:entity aliases:aliases];

    [build setSpans:spans || @{}];
    [build setComputed:computed || @{}];

    var predicate = OISSimplified([build predicate:expression]);

    if (!predicate && error)
        @deref(error) = [build error] || ODataServiceError(400, @"The filter does not apply");

    return predicate;
}

// The date attributes whose spans an expression's month() and the rest
// need; what cannot be read is left out.
- (CPArray)spanAttributesOfExpression:(ODataExpression)expression entity:(CPEntityDescription)entity
                              aliases:(CPDictionary)aliases computed:(CPDictionary)computed
{
    var build = [self buildForEntity:entity aliases:aliases];

    [build setWanted:[CPMutableDictionary dictionary]];
    [build setComputed:computed || @{}];
    [build predicate:expression];

    return [[build wanted] allValues];
}

// Whether what an expression stands for (a $filter's predicate, an
// $orderby item's value) is, as built, for memory, over objects read:
// it reads the elements of a collection of values (any, all or $count of
// an attribute holding an array), or measures a distance (geo.distance). A
// store that keeps these where it can ask them takes what
// ODataStorePredicate makes of it; any other has none of it. One that
// cannot be built at all is NO: building it says why.
- (BOOL)expressionIsForMemory:(ODataExpression)expression entity:(CPEntityDescription)entity
                      aliases:(CPDictionary)aliases computed:(CPDictionary)computed
{
    var build = [self buildForEntity:entity aliases:aliases];

    [build setWanted:[CPMutableDictionary dictionary]];  // a date's span is not read to know
    [build setComputed:computed || @{}];
    [build predicate:expression];  // a value's too: what is no condition is read as a term

    return [build readsValues];
}

// $compute (Part 2 section 5.1.3): its names stand for their expressions,
// and a join's alias ($apply's join, as a CPEntityDescription) for the
// joined member, an entity of that type, by alias, in the filter and the
// ordering. A value's expression, to be evaluated with each object (in
// memory); and an ordering, as key paths where each item is one, else
// (inMemory YES) as descriptors that compare the objects' values, which a
// store cannot sort by.
- (CPPredicate)predicateForExpression:(ODataExpression)expression
                               entity:(CPEntityDescription)entity
                              aliases:(CPDictionary)aliases
                             computed:(CPDictionary)computed
                              context:(CPManagedObjectContext)context
                                error:(@ref)error
{
    var build = [self buildForEntity:entity aliases:aliases];

    [build setContext:context];
    [build setComputed:computed || @{}];

    var predicate = OISSimplified([build predicate:expression]);

    if (!predicate && error)
        @deref(error) = [build error] || ODataServiceError(400, @"The filter does not apply");

    return predicate;
}

- (CPExpression)valueExpressionForExpression:(ODataExpression)expression
                                      entity:(CPEntityDescription)entity
                                     aliases:(CPDictionary)aliases
                                    computed:(CPDictionary)computed
                                       error:(@ref)error
{
    var build = [self buildForEntity:entity aliases:aliases];

    [build setComputed:computed || @{}];

    var t = [build term:expression];

    if (t && ([t kind] == OISTermEntity || [t kind] == OISTermCollection))
    {
        [build fail:400 message:[expression description] + @" is not a value"];
        t = nil;
    }

    var value = t ? [build valueExpression:t typedBy:nil] : nil;

    if (!value && error)
        @deref(error) = [build error] || ODataServiceError(400, [expression description] + @" is not a value");

    return value;
}

- (CPArray)sortDescriptorsForOrderBy:(CPArray)items entity:(CPEntityDescription)entity computed:(CPDictionary)computed
                            inMemory:(@ref)inMemory error:(@ref)error
{
    @deref(inMemory) = NO;

    var keyPathError = nil,
        // A computed name that stands for a property path is that path: the
        // store sorts by it. Anything beyond a path (a computed value, an
        // arithmetic expression) is sorted here: a store sorts by key paths only.
        keyPaths = [self keyPathSortForOrderBy:items entity:entity computed:computed error:@ref(keyPathError)];

    if (keyPaths)
        return keyPaths;

    if (![computed count] && [keyPathError code] != 501)
    {
        if (error)
            @deref(error) = keyPathError;

        return nil;
    }

    @deref(inMemory) = YES;

    // Each item's value with each object, compared: nulls first, as OData
    // sorts them ascending.
    var descriptors = [CPMutableArray array];

    for (var i = 0; i < [items count]; i++)
    {
        var value = [self valueExpressionForExpression:[items[i] expression] entity:entity aliases:nil computed:computed error:error];

        if (!value)
            return nil;

        [descriptors addObject:[[OISValueSortDescriptor alloc] initWithValue:value ascending:![items[i] descending]]];
    }

    return descriptors;
}

// $orderby: each item a property path through to-one relationships, or a
// to-many relationship's $count.
- (CPArray)sortDescriptorsForOrderBy:(CPArray)items entity:(CPEntityDescription)entity error:(@ref)error
{
    return [self keyPathSortForOrderBy:items entity:entity computed:nil error:error];
}

- (CPArray)keyPathSortForOrderBy:(CPArray)items entity:(CPEntityDescription)entity computed:(CPDictionary)computed error:(@ref)error
{
    var build = [self buildForEntity:entity aliases:nil];

    [build setSorting:YES];
    [build setComputed:computed];

    var descriptors = [CPMutableArray array];

    for (var i = 0; i < [items count]; i++)
    {
        var item = items[i],
            t = [build term:[item expression]];

        if (t && [t kind] == OISTermValue && ![t expression] && [t keyPath] && [t attribute] &&
            [[_mapper values] edmTypeOfAttribute:[t attribute]] == ODataEdmGeographyPoint)
        {
            // Points have no order: by how far one is from another, they do.
            [build fail:400 message:[[item expression] description] + @" is a point, with no order: geo.distance(" + [[item expression] description] + @", a point) has one"];
            t = nil;
        }

        if (t && ([t kind] != OISTermValue || [t expression] || [t caseFunction] || [t variable] || ![t keyPath] || [t guard]))
        {
            [build unsupported:@"Ordering by " + [[item expression] description]];
            t = nil;
        }

        if (!t)
        {
            if (error)
                @deref(error) = [build error];

            return nil;
        }

        [descriptors addObject:[CPSortDescriptor sortDescriptorWithKey:[t keyPath] ascending:![item descending]]];
    }

    return descriptors;
}

// A path of wire names (Category/CategoryName) as a Core Data key path
// (category.name), through to-one relationships; the property it ends at
// through `property`. nil, with a 400, for a name that is not there.
- (CPString)keyPathForPath:(CPArray)path entity:(CPEntityDescription)entity property:(@ref)property error:(@ref)error
{
    var keys = [CPMutableArray array],
        current = entity,
        found = nil;

    for (var i = 0; i < [path count]; i++)
    {
        var name = path[i];

        found = current ? [_mapper propertyForWireName:name entity:current] : nil;

        if (!found)
        {
            if (error)
                @deref(error) = ODataServiceError(400, ([current name] || @"A value") + @" has no property " + name);

            return nil;
        }

        [keys addObject:[found name]];

        var relationship = [found isKindOfClass:[CPRelationshipDescription class]] ? found : nil;

        if ([relationship isToMany] && i + 1 < [path count])
        {
            if (error)
                @deref(error) = ODataServiceError(400, name + @" is a collection");

            return nil;
        }

        current = [relationship destinationEntity];
    }

    if (property)
        @deref(property) = found;

    return [keys componentsJoinedByString:@"."];
}

@end
