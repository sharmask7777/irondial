// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'api.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

T _$identity<T>(T value) => value;

final _privateConstructorUsedError = UnsupportedError(
  'It seems like you constructed your class using `MyClass._()`. This constructor is only meant to be used by freezed and you are not supposed to need it nor use it.\nPlease check the documentation here for more information: https://github.com/rrousselGit/freezed#adding-getters-and-methods-to-our-models',
);

/// @nodoc
mixin _$BridgeError {
  String get message => throw _privateConstructorUsedError;
  @optionalTypeArgs
  TResult when<TResult extends Object?>({
    required TResult Function(String message) db,
    required TResult Function(String message) portability,
    required TResult Function(String message) lockPoisoned,
    required TResult Function(String message) invalidInput,
  }) => throw _privateConstructorUsedError;
  @optionalTypeArgs
  TResult? whenOrNull<TResult extends Object?>({
    TResult? Function(String message)? db,
    TResult? Function(String message)? portability,
    TResult? Function(String message)? lockPoisoned,
    TResult? Function(String message)? invalidInput,
  }) => throw _privateConstructorUsedError;
  @optionalTypeArgs
  TResult maybeWhen<TResult extends Object?>({
    TResult Function(String message)? db,
    TResult Function(String message)? portability,
    TResult Function(String message)? lockPoisoned,
    TResult Function(String message)? invalidInput,
    required TResult orElse(),
  }) => throw _privateConstructorUsedError;
  @optionalTypeArgs
  TResult map<TResult extends Object?>({
    required TResult Function(BridgeError_Db value) db,
    required TResult Function(BridgeError_Portability value) portability,
    required TResult Function(BridgeError_LockPoisoned value) lockPoisoned,
    required TResult Function(BridgeError_InvalidInput value) invalidInput,
  }) => throw _privateConstructorUsedError;
  @optionalTypeArgs
  TResult? mapOrNull<TResult extends Object?>({
    TResult? Function(BridgeError_Db value)? db,
    TResult? Function(BridgeError_Portability value)? portability,
    TResult? Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult? Function(BridgeError_InvalidInput value)? invalidInput,
  }) => throw _privateConstructorUsedError;
  @optionalTypeArgs
  TResult maybeMap<TResult extends Object?>({
    TResult Function(BridgeError_Db value)? db,
    TResult Function(BridgeError_Portability value)? portability,
    TResult Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult Function(BridgeError_InvalidInput value)? invalidInput,
    required TResult orElse(),
  }) => throw _privateConstructorUsedError;

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  $BridgeErrorCopyWith<BridgeError> get copyWith =>
      throw _privateConstructorUsedError;
}

/// @nodoc
abstract class $BridgeErrorCopyWith<$Res> {
  factory $BridgeErrorCopyWith(
    BridgeError value,
    $Res Function(BridgeError) then,
  ) = _$BridgeErrorCopyWithImpl<$Res, BridgeError>;
  @useResult
  $Res call({String message});
}

/// @nodoc
class _$BridgeErrorCopyWithImpl<$Res, $Val extends BridgeError>
    implements $BridgeErrorCopyWith<$Res> {
  _$BridgeErrorCopyWithImpl(this._value, this._then);

  // ignore: unused_field
  final $Val _value;
  // ignore: unused_field
  final $Res Function($Val) _then;

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  @override
  $Res call({Object? message = null}) {
    return _then(
      _value.copyWith(
            message: null == message
                ? _value.message
                : message // ignore: cast_nullable_to_non_nullable
                      as String,
          )
          as $Val,
    );
  }
}

/// @nodoc
abstract class _$$BridgeError_DbImplCopyWith<$Res>
    implements $BridgeErrorCopyWith<$Res> {
  factory _$$BridgeError_DbImplCopyWith(
    _$BridgeError_DbImpl value,
    $Res Function(_$BridgeError_DbImpl) then,
  ) = __$$BridgeError_DbImplCopyWithImpl<$Res>;
  @override
  @useResult
  $Res call({String message});
}

/// @nodoc
class __$$BridgeError_DbImplCopyWithImpl<$Res>
    extends _$BridgeErrorCopyWithImpl<$Res, _$BridgeError_DbImpl>
    implements _$$BridgeError_DbImplCopyWith<$Res> {
  __$$BridgeError_DbImplCopyWithImpl(
    _$BridgeError_DbImpl _value,
    $Res Function(_$BridgeError_DbImpl) _then,
  ) : super(_value, _then);

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  @override
  $Res call({Object? message = null}) {
    return _then(
      _$BridgeError_DbImpl(
        message: null == message
            ? _value.message
            : message // ignore: cast_nullable_to_non_nullable
                  as String,
      ),
    );
  }
}

/// @nodoc

class _$BridgeError_DbImpl extends BridgeError_Db {
  const _$BridgeError_DbImpl({required this.message}) : super._();

  @override
  final String message;

  @override
  String toString() {
    return 'BridgeError.db(message: $message)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is _$BridgeError_DbImpl &&
            (identical(other.message, message) || other.message == message));
  }

  @override
  int get hashCode => Object.hash(runtimeType, message);

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @override
  @pragma('vm:prefer-inline')
  _$$BridgeError_DbImplCopyWith<_$BridgeError_DbImpl> get copyWith =>
      __$$BridgeError_DbImplCopyWithImpl<_$BridgeError_DbImpl>(
        this,
        _$identity,
      );

  @override
  @optionalTypeArgs
  TResult when<TResult extends Object?>({
    required TResult Function(String message) db,
    required TResult Function(String message) portability,
    required TResult Function(String message) lockPoisoned,
    required TResult Function(String message) invalidInput,
  }) {
    return db(message);
  }

  @override
  @optionalTypeArgs
  TResult? whenOrNull<TResult extends Object?>({
    TResult? Function(String message)? db,
    TResult? Function(String message)? portability,
    TResult? Function(String message)? lockPoisoned,
    TResult? Function(String message)? invalidInput,
  }) {
    return db?.call(message);
  }

  @override
  @optionalTypeArgs
  TResult maybeWhen<TResult extends Object?>({
    TResult Function(String message)? db,
    TResult Function(String message)? portability,
    TResult Function(String message)? lockPoisoned,
    TResult Function(String message)? invalidInput,
    required TResult orElse(),
  }) {
    if (db != null) {
      return db(message);
    }
    return orElse();
  }

  @override
  @optionalTypeArgs
  TResult map<TResult extends Object?>({
    required TResult Function(BridgeError_Db value) db,
    required TResult Function(BridgeError_Portability value) portability,
    required TResult Function(BridgeError_LockPoisoned value) lockPoisoned,
    required TResult Function(BridgeError_InvalidInput value) invalidInput,
  }) {
    return db(this);
  }

  @override
  @optionalTypeArgs
  TResult? mapOrNull<TResult extends Object?>({
    TResult? Function(BridgeError_Db value)? db,
    TResult? Function(BridgeError_Portability value)? portability,
    TResult? Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult? Function(BridgeError_InvalidInput value)? invalidInput,
  }) {
    return db?.call(this);
  }

  @override
  @optionalTypeArgs
  TResult maybeMap<TResult extends Object?>({
    TResult Function(BridgeError_Db value)? db,
    TResult Function(BridgeError_Portability value)? portability,
    TResult Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult Function(BridgeError_InvalidInput value)? invalidInput,
    required TResult orElse(),
  }) {
    if (db != null) {
      return db(this);
    }
    return orElse();
  }
}

abstract class BridgeError_Db extends BridgeError {
  const factory BridgeError_Db({required String message}) =
      _$BridgeError_DbImpl;
  const BridgeError_Db._() : super._();

  @override
  String get message;

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @override
  @JsonKey(includeFromJson: false, includeToJson: false)
  _$$BridgeError_DbImplCopyWith<_$BridgeError_DbImpl> get copyWith =>
      throw _privateConstructorUsedError;
}

/// @nodoc
abstract class _$$BridgeError_PortabilityImplCopyWith<$Res>
    implements $BridgeErrorCopyWith<$Res> {
  factory _$$BridgeError_PortabilityImplCopyWith(
    _$BridgeError_PortabilityImpl value,
    $Res Function(_$BridgeError_PortabilityImpl) then,
  ) = __$$BridgeError_PortabilityImplCopyWithImpl<$Res>;
  @override
  @useResult
  $Res call({String message});
}

/// @nodoc
class __$$BridgeError_PortabilityImplCopyWithImpl<$Res>
    extends _$BridgeErrorCopyWithImpl<$Res, _$BridgeError_PortabilityImpl>
    implements _$$BridgeError_PortabilityImplCopyWith<$Res> {
  __$$BridgeError_PortabilityImplCopyWithImpl(
    _$BridgeError_PortabilityImpl _value,
    $Res Function(_$BridgeError_PortabilityImpl) _then,
  ) : super(_value, _then);

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  @override
  $Res call({Object? message = null}) {
    return _then(
      _$BridgeError_PortabilityImpl(
        message: null == message
            ? _value.message
            : message // ignore: cast_nullable_to_non_nullable
                  as String,
      ),
    );
  }
}

/// @nodoc

class _$BridgeError_PortabilityImpl extends BridgeError_Portability {
  const _$BridgeError_PortabilityImpl({required this.message}) : super._();

  @override
  final String message;

  @override
  String toString() {
    return 'BridgeError.portability(message: $message)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is _$BridgeError_PortabilityImpl &&
            (identical(other.message, message) || other.message == message));
  }

  @override
  int get hashCode => Object.hash(runtimeType, message);

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @override
  @pragma('vm:prefer-inline')
  _$$BridgeError_PortabilityImplCopyWith<_$BridgeError_PortabilityImpl>
  get copyWith =>
      __$$BridgeError_PortabilityImplCopyWithImpl<
        _$BridgeError_PortabilityImpl
      >(this, _$identity);

  @override
  @optionalTypeArgs
  TResult when<TResult extends Object?>({
    required TResult Function(String message) db,
    required TResult Function(String message) portability,
    required TResult Function(String message) lockPoisoned,
    required TResult Function(String message) invalidInput,
  }) {
    return portability(message);
  }

  @override
  @optionalTypeArgs
  TResult? whenOrNull<TResult extends Object?>({
    TResult? Function(String message)? db,
    TResult? Function(String message)? portability,
    TResult? Function(String message)? lockPoisoned,
    TResult? Function(String message)? invalidInput,
  }) {
    return portability?.call(message);
  }

  @override
  @optionalTypeArgs
  TResult maybeWhen<TResult extends Object?>({
    TResult Function(String message)? db,
    TResult Function(String message)? portability,
    TResult Function(String message)? lockPoisoned,
    TResult Function(String message)? invalidInput,
    required TResult orElse(),
  }) {
    if (portability != null) {
      return portability(message);
    }
    return orElse();
  }

  @override
  @optionalTypeArgs
  TResult map<TResult extends Object?>({
    required TResult Function(BridgeError_Db value) db,
    required TResult Function(BridgeError_Portability value) portability,
    required TResult Function(BridgeError_LockPoisoned value) lockPoisoned,
    required TResult Function(BridgeError_InvalidInput value) invalidInput,
  }) {
    return portability(this);
  }

  @override
  @optionalTypeArgs
  TResult? mapOrNull<TResult extends Object?>({
    TResult? Function(BridgeError_Db value)? db,
    TResult? Function(BridgeError_Portability value)? portability,
    TResult? Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult? Function(BridgeError_InvalidInput value)? invalidInput,
  }) {
    return portability?.call(this);
  }

  @override
  @optionalTypeArgs
  TResult maybeMap<TResult extends Object?>({
    TResult Function(BridgeError_Db value)? db,
    TResult Function(BridgeError_Portability value)? portability,
    TResult Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult Function(BridgeError_InvalidInput value)? invalidInput,
    required TResult orElse(),
  }) {
    if (portability != null) {
      return portability(this);
    }
    return orElse();
  }
}

abstract class BridgeError_Portability extends BridgeError {
  const factory BridgeError_Portability({required String message}) =
      _$BridgeError_PortabilityImpl;
  const BridgeError_Portability._() : super._();

  @override
  String get message;

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @override
  @JsonKey(includeFromJson: false, includeToJson: false)
  _$$BridgeError_PortabilityImplCopyWith<_$BridgeError_PortabilityImpl>
  get copyWith => throw _privateConstructorUsedError;
}

/// @nodoc
abstract class _$$BridgeError_LockPoisonedImplCopyWith<$Res>
    implements $BridgeErrorCopyWith<$Res> {
  factory _$$BridgeError_LockPoisonedImplCopyWith(
    _$BridgeError_LockPoisonedImpl value,
    $Res Function(_$BridgeError_LockPoisonedImpl) then,
  ) = __$$BridgeError_LockPoisonedImplCopyWithImpl<$Res>;
  @override
  @useResult
  $Res call({String message});
}

/// @nodoc
class __$$BridgeError_LockPoisonedImplCopyWithImpl<$Res>
    extends _$BridgeErrorCopyWithImpl<$Res, _$BridgeError_LockPoisonedImpl>
    implements _$$BridgeError_LockPoisonedImplCopyWith<$Res> {
  __$$BridgeError_LockPoisonedImplCopyWithImpl(
    _$BridgeError_LockPoisonedImpl _value,
    $Res Function(_$BridgeError_LockPoisonedImpl) _then,
  ) : super(_value, _then);

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  @override
  $Res call({Object? message = null}) {
    return _then(
      _$BridgeError_LockPoisonedImpl(
        message: null == message
            ? _value.message
            : message // ignore: cast_nullable_to_non_nullable
                  as String,
      ),
    );
  }
}

/// @nodoc

class _$BridgeError_LockPoisonedImpl extends BridgeError_LockPoisoned {
  const _$BridgeError_LockPoisonedImpl({required this.message}) : super._();

  @override
  final String message;

  @override
  String toString() {
    return 'BridgeError.lockPoisoned(message: $message)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is _$BridgeError_LockPoisonedImpl &&
            (identical(other.message, message) || other.message == message));
  }

  @override
  int get hashCode => Object.hash(runtimeType, message);

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @override
  @pragma('vm:prefer-inline')
  _$$BridgeError_LockPoisonedImplCopyWith<_$BridgeError_LockPoisonedImpl>
  get copyWith =>
      __$$BridgeError_LockPoisonedImplCopyWithImpl<
        _$BridgeError_LockPoisonedImpl
      >(this, _$identity);

  @override
  @optionalTypeArgs
  TResult when<TResult extends Object?>({
    required TResult Function(String message) db,
    required TResult Function(String message) portability,
    required TResult Function(String message) lockPoisoned,
    required TResult Function(String message) invalidInput,
  }) {
    return lockPoisoned(message);
  }

  @override
  @optionalTypeArgs
  TResult? whenOrNull<TResult extends Object?>({
    TResult? Function(String message)? db,
    TResult? Function(String message)? portability,
    TResult? Function(String message)? lockPoisoned,
    TResult? Function(String message)? invalidInput,
  }) {
    return lockPoisoned?.call(message);
  }

  @override
  @optionalTypeArgs
  TResult maybeWhen<TResult extends Object?>({
    TResult Function(String message)? db,
    TResult Function(String message)? portability,
    TResult Function(String message)? lockPoisoned,
    TResult Function(String message)? invalidInput,
    required TResult orElse(),
  }) {
    if (lockPoisoned != null) {
      return lockPoisoned(message);
    }
    return orElse();
  }

  @override
  @optionalTypeArgs
  TResult map<TResult extends Object?>({
    required TResult Function(BridgeError_Db value) db,
    required TResult Function(BridgeError_Portability value) portability,
    required TResult Function(BridgeError_LockPoisoned value) lockPoisoned,
    required TResult Function(BridgeError_InvalidInput value) invalidInput,
  }) {
    return lockPoisoned(this);
  }

  @override
  @optionalTypeArgs
  TResult? mapOrNull<TResult extends Object?>({
    TResult? Function(BridgeError_Db value)? db,
    TResult? Function(BridgeError_Portability value)? portability,
    TResult? Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult? Function(BridgeError_InvalidInput value)? invalidInput,
  }) {
    return lockPoisoned?.call(this);
  }

  @override
  @optionalTypeArgs
  TResult maybeMap<TResult extends Object?>({
    TResult Function(BridgeError_Db value)? db,
    TResult Function(BridgeError_Portability value)? portability,
    TResult Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult Function(BridgeError_InvalidInput value)? invalidInput,
    required TResult orElse(),
  }) {
    if (lockPoisoned != null) {
      return lockPoisoned(this);
    }
    return orElse();
  }
}

abstract class BridgeError_LockPoisoned extends BridgeError {
  const factory BridgeError_LockPoisoned({required String message}) =
      _$BridgeError_LockPoisonedImpl;
  const BridgeError_LockPoisoned._() : super._();

  @override
  String get message;

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @override
  @JsonKey(includeFromJson: false, includeToJson: false)
  _$$BridgeError_LockPoisonedImplCopyWith<_$BridgeError_LockPoisonedImpl>
  get copyWith => throw _privateConstructorUsedError;
}

/// @nodoc
abstract class _$$BridgeError_InvalidInputImplCopyWith<$Res>
    implements $BridgeErrorCopyWith<$Res> {
  factory _$$BridgeError_InvalidInputImplCopyWith(
    _$BridgeError_InvalidInputImpl value,
    $Res Function(_$BridgeError_InvalidInputImpl) then,
  ) = __$$BridgeError_InvalidInputImplCopyWithImpl<$Res>;
  @override
  @useResult
  $Res call({String message});
}

/// @nodoc
class __$$BridgeError_InvalidInputImplCopyWithImpl<$Res>
    extends _$BridgeErrorCopyWithImpl<$Res, _$BridgeError_InvalidInputImpl>
    implements _$$BridgeError_InvalidInputImplCopyWith<$Res> {
  __$$BridgeError_InvalidInputImplCopyWithImpl(
    _$BridgeError_InvalidInputImpl _value,
    $Res Function(_$BridgeError_InvalidInputImpl) _then,
  ) : super(_value, _then);

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @pragma('vm:prefer-inline')
  @override
  $Res call({Object? message = null}) {
    return _then(
      _$BridgeError_InvalidInputImpl(
        message: null == message
            ? _value.message
            : message // ignore: cast_nullable_to_non_nullable
                  as String,
      ),
    );
  }
}

/// @nodoc

class _$BridgeError_InvalidInputImpl extends BridgeError_InvalidInput {
  const _$BridgeError_InvalidInputImpl({required this.message}) : super._();

  @override
  final String message;

  @override
  String toString() {
    return 'BridgeError.invalidInput(message: $message)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is _$BridgeError_InvalidInputImpl &&
            (identical(other.message, message) || other.message == message));
  }

  @override
  int get hashCode => Object.hash(runtimeType, message);

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @JsonKey(includeFromJson: false, includeToJson: false)
  @override
  @pragma('vm:prefer-inline')
  _$$BridgeError_InvalidInputImplCopyWith<_$BridgeError_InvalidInputImpl>
  get copyWith =>
      __$$BridgeError_InvalidInputImplCopyWithImpl<
        _$BridgeError_InvalidInputImpl
      >(this, _$identity);

  @override
  @optionalTypeArgs
  TResult when<TResult extends Object?>({
    required TResult Function(String message) db,
    required TResult Function(String message) portability,
    required TResult Function(String message) lockPoisoned,
    required TResult Function(String message) invalidInput,
  }) {
    return invalidInput(message);
  }

  @override
  @optionalTypeArgs
  TResult? whenOrNull<TResult extends Object?>({
    TResult? Function(String message)? db,
    TResult? Function(String message)? portability,
    TResult? Function(String message)? lockPoisoned,
    TResult? Function(String message)? invalidInput,
  }) {
    return invalidInput?.call(message);
  }

  @override
  @optionalTypeArgs
  TResult maybeWhen<TResult extends Object?>({
    TResult Function(String message)? db,
    TResult Function(String message)? portability,
    TResult Function(String message)? lockPoisoned,
    TResult Function(String message)? invalidInput,
    required TResult orElse(),
  }) {
    if (invalidInput != null) {
      return invalidInput(message);
    }
    return orElse();
  }

  @override
  @optionalTypeArgs
  TResult map<TResult extends Object?>({
    required TResult Function(BridgeError_Db value) db,
    required TResult Function(BridgeError_Portability value) portability,
    required TResult Function(BridgeError_LockPoisoned value) lockPoisoned,
    required TResult Function(BridgeError_InvalidInput value) invalidInput,
  }) {
    return invalidInput(this);
  }

  @override
  @optionalTypeArgs
  TResult? mapOrNull<TResult extends Object?>({
    TResult? Function(BridgeError_Db value)? db,
    TResult? Function(BridgeError_Portability value)? portability,
    TResult? Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult? Function(BridgeError_InvalidInput value)? invalidInput,
  }) {
    return invalidInput?.call(this);
  }

  @override
  @optionalTypeArgs
  TResult maybeMap<TResult extends Object?>({
    TResult Function(BridgeError_Db value)? db,
    TResult Function(BridgeError_Portability value)? portability,
    TResult Function(BridgeError_LockPoisoned value)? lockPoisoned,
    TResult Function(BridgeError_InvalidInput value)? invalidInput,
    required TResult orElse(),
  }) {
    if (invalidInput != null) {
      return invalidInput(this);
    }
    return orElse();
  }
}

abstract class BridgeError_InvalidInput extends BridgeError {
  const factory BridgeError_InvalidInput({required String message}) =
      _$BridgeError_InvalidInputImpl;
  const BridgeError_InvalidInput._() : super._();

  @override
  String get message;

  /// Create a copy of BridgeError
  /// with the given fields replaced by the non-null parameter values.
  @override
  @JsonKey(includeFromJson: false, includeToJson: false)
  _$$BridgeError_InvalidInputImplCopyWith<_$BridgeError_InvalidInputImpl>
  get copyWith => throw _privateConstructorUsedError;
}
