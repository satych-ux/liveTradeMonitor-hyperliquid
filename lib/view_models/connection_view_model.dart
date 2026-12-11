import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:wallet_monitor/services/hyperliquid_socket.dart';

class ConnectionStatus extends Equatable {
  const ConnectionStatus({
    this.state = SocketState.idle,
    this.retryIn,
    this.throttledUntil,
  });
  final SocketState state;
  final Duration? retryIn;
  final DateTime? throttledUntil;
  @override
  List<Object?> get props => [state, retryIn, throttledUntil];
}

/// Socket health + REST throttle, shared by all wallets.
class ConnectionViewModel extends Cubit<ConnectionStatus> {
  ConnectionViewModel() : super(const ConnectionStatus());

  void socket(SocketState s, Duration? retryIn) {
    if (!isClosed) {
      emit(
        ConnectionStatus(
          state: s,
          retryIn: retryIn,
          throttledUntil: state.throttledUntil,
        ),
      );
    }
  }

  void throttle(DateTime? until) {
    if (!isClosed) {
      emit(
        ConnectionStatus(
          state: state.state,
          retryIn: state.retryIn,
          throttledUntil: until,
        ),
      );
    }
  }
}
